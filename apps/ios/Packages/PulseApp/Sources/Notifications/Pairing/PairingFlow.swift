import ConnectionStore
import Foundation
import NotificationsCore
import Observation
import Onboarding
import OSLog
import PulseKit
@preconcurrency import UserNotifications

// MARK: - PairingTokenBox

/// Holds the revealed pairing token for one run. The `String` exists only here, from the moment the pairing link is
/// received until `take()` (by the push controller, at lane entry) or `discard()` (every other exit). Not printable,
/// not reflectable, not `Codable`, not `Equatable`, and never logged.
///
/// Concurrency domain: `@MainActor` (so it is `Sendable` and can ride in `PushOperation`).
///
/// "Cleared" means the last reference to the `String` is dropped. Swift gives no guarantee that the bytes are
/// overwritten, and this type does not claim it.
@MainActor
final class PairingTokenBox: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  private var value: String?
  /// `true` once `take()` has returned a value. A taken box can no longer be withdrawn (the run is committed).
  private(set) var isTaken = false

  /// Created with a value that already matched `PushLimits.pairTokenPattern`.
  init(_ value: String) { self.value = value }

  /// Returns the token once and clears it. Later calls, and calls after `discard()`, return `nil`.
  func take() -> String? {
    guard let v = value else { return nil }
    value = nil
    isTaken = true
    return v
  }

  /// Clears the token without using it. Idempotent.
  func discard() { value = nil }

  /// `true` while the token is still held (neither taken nor discarded).
  var isLive: Bool { value != nil }

  nonisolated var description: String { "<redacted>" }
  nonisolated var debugDescription: String { "<redacted>" }
  nonisolated var customMirror: Mirror { Mirror(self, children: [:]) }
}

// MARK: - PairingLane

/// The part of `PushController` the pairing flow uses. Tests may supply a fake.
@MainActor
protocol PairingLane: AnyObject {
  /// The located push server, or `nil` when push is off.
  var pushServer: ServerID? { get }
  /// Returns once start-up has located the pairing and seeded the epoch log. Returns at once afterwards. Returns
  /// early (without starting) if the calling task is cancelled.
  func waitUntilStarted() async
  /// Enqueues `op` on the serial lane and returns its result when the job finishes.
  func enqueue(_ op: PushOperation) async -> PushOperationResult
}

// MARK: - PairingRedeemJob

/// Everything one redemption needs. Built by the flow after permission was granted.
struct PairingRedeemJob: Sendable {
  /// Taken once by the controller at lane entry, before any effect. `nil` from `take()` drops the job.
  let token: PairingTokenBox
  let server: ServerID
  /// Trimmed and validated. The controller re-validates it when it builds the request.
  let displayName: String
  /// The relationship the operator confirmed. Checked against the located push server at lane entry.
  let mode: PairingMode
  /// The permission read after the prompt, so the first status resolve has it without waiting for an activation.
  let permission: PermissionSnapshot
}

// MARK: - PairingFlow

/// Owns the `pair` claim and the at-most-one running pairing attempt.
///
/// Concurrency domain: `@MainActor`. One instance per app, built at install and owned by the notifications
/// coordinator. Its `presentation` drives the pairing sheet: one sheet per run whose content changes by step.
@MainActor @Observable
final class PairingFlow {
  /// What the pairing sheet shows; `nil` when no sheet is up. Its `id` is stable for a run.
  private(set) var presentation: PairingPresentation?

  /// The step of the current run, for tests and diagnostics. `nil` when idle.
  var currentStep: PairingStep? { current?.step }

  /// Waited for after the other modals clear, so their sheet has finished dismissing.
  static let presentationSettle: Duration = .milliseconds(500)
  /// Upper bound on waiting for the notifications start-up to locate the pairing.
  static let readinessBound: Duration = .seconds(10)
  /// Fallback when a yielded sheet reports no dismissal.
  static let dismissFallback: Duration = .seconds(1)

  @ObservationIgnored private var current: PairingRun?
  /// The newest token that arrived while `current` was committed. Older queued tokens are discarded at once.
  @ObservationIgnored private var queued: (server: ServerID, token: PairingTokenBox)?
  /// Continuations to run once the sheet has dismissed (`yield(then:)`). Emptied when they run, so each runs once.
  @ObservationIgnored private var afterDismiss: [@MainActor () -> Void] = []
  /// Runs `afterDismiss` when no dismissal is reported within `dismissFallback`.
  @ObservationIgnored private var dismissFallbackTask: Task<Void, Never>?
  @ObservationIgnored private var attached = false
  @ObservationIgnored let dependencies: PairingDependencies
  @ObservationIgnored private let signposter = OSSignposter(logger: PushLog.logger)
  #if DEBUG
  /// Test seam: the most recent run's token box, so tests can assert it was discarded. Never read in the app.
  @ObservationIgnored private(set) var debugLastToken: PairingTokenBox?
  /// Test seam: the token waiting behind a committed run. Never read in the app.
  var debugQueuedToken: PairingTokenBox? { queued?.token }
  #endif

  init(dependencies: PairingDependencies) { self.dependencies = dependencies }

  /// Registers the `pair` claim. Call once. A second call is a programmer error, as a second claim would be.
  func attach(to broker: LinkParameterBroker) {
    guard !attached else {
      assertionFailure("PairingFlow.attach called twice")
      return
    }
    attached = true
    broker.claim("pair") { [weak self] server, secret in
      self?.receive(server: server, secret: secret)
    }
  }

  /// The broker handler body. Synchronous: reveals the value once, validates it, and starts or queues a run.
  func receive(server: ServerID, secret: SecretParameter) {
    let raw = secret.revealForRedemption()
    guard PushLimits.isPairToken(raw) else {
      let id = server.raw.uuidString
      PushLog.logger.info("push.pair.outcome server=\(id, privacy: .public) mode=none outcome=invalidToken")
      emit("push.pair.outcome server=\(id) mode=none outcome=invalidToken")
      return
    }
    let box = PairingTokenBox(raw)
    let id = server.raw.uuidString
    PushLog.logger.info("push.pair.claimed server=\(id, privacy: .public)")
    emit("push.pair.claimed server=\(id)")
    if let run = current {
      if run.isCommitted {
        // A redemption on the wire cannot be withdrawn: keep only the newest token for afterwards.
        queued?.token.discard()
        queued = (server, box)
        return
      }
      supersede(run)
    }
    start(server: server, token: box)
  }

  /// Takes the sheet down, then calls `deliver` once it has dismissed. Called before another connect link is
  /// presented. Calls `deliver` at once when no sheet is up and no earlier dismissal is still pending.
  ///
  /// A run that has not committed is cancelled (the new link supersedes it). A committed redemption continues
  /// headless: its outcome is logged but not presented. A result or guidance on screen finishes its run.
  func yield(then deliver: @escaping @MainActor () -> Void) {
    guard presentation != nil || !afterDismiss.isEmpty else {
      deliver()
      return
    }
    afterDismiss.append(deliver)
    if let run = current, presentation?.id == run.id {
      switch run.step {
      case .showingResult(let end):
        finish(run, end)
      case .permissionGuidance:
        finish(run, .permissionDenied)
      case .redeeming where run.isCommitted:
        run.isHeadless = true
      case .redeeming:
        // The lane has not taken the token yet: withdrawing it ends the run `.superseded` when the lane returns.
        run.isHeadless = true
        supersede(run)
      case .awaitingReadiness, .checkingCapability, .confirming, .requestingPermission:
        supersede(run)
      case .finished:
        break
      }
    }
    presentation = nil
    armDismissFallback()
  }

  /// Bound to the sheet's `onDismiss`: runs the pending `yield` continuations exactly once.
  func presentationDidDismiss() {
    runAfterDismiss()
  }

  private func armDismissFallback() {
    guard dismissFallbackTask == nil else { return }
    let clock = dependencies.clock
    dismissFallbackTask = Task { @MainActor [weak self] in
      try? await clock.sleep(for: Self.dismissFallback)
      guard !Task.isCancelled else { return }
      self?.runAfterDismiss()
    }
  }

  private func runAfterDismiss() {
    dismissFallbackTask?.cancel()
    dismissFallbackTask = nil
    let pending = afterDismiss
    afterDismiss = []
    for deliver in pending { deliver() }
  }

  /// The operator swiped the sheet down. Runs the step's cancel action. Working steps cannot be swiped away.
  func presentationSwipedAway() {
    guard let presentation else { return }
    switch presentation.content {
    case .confirmation(let model): model.decline()
    case .permissionGuidance(let model): model.done()
    case .result(let model): model.done()
    case .permissionPending, .working: break
    }
  }

  /// How the incoming server relates to the located push server. Pure; the rule lives in the reducer, which drops a
  /// request whose mode disagrees with its own, so both sides must use the same function.
  static func mode(for incoming: ServerID, pushServer: ServerID?) -> PairingMode {
    RegistrationMachine.pairingMode(for: PushServerKey(incoming), current: pushServer.map { PushServerKey($0) })
  }

  // MARK: Run lifecycle

  private func start(server: ServerID, token: PairingTokenBox) {
    let run = PairingRun(server: server, token: token)
    run.nickname = dependencies.store.server(server)?.nickname
    #if DEBUG
    debugLastToken = token
    #endif
    current = run
    run.task = Task { @MainActor [weak self] in await self?.execute(run) }
  }

  /// Cancels a run that has not committed and ends it `.superseded`. A run in its redeeming step before the lane
  /// took the token is not cancelled: the lane returns `.dropped(.tokenWithdrawn)` and the run ends itself.
  private func supersede(_ run: PairingRun) {
    let ending = run.cancel()
    if ending { finish(run, .superseded) }
  }

  private func alive(_ run: PairingRun) -> Bool { !run.isEnded }

  private func execute(_ run: PairingRun) async {
    let ready = await Self.withTimeout(Self.readinessBound, clock: dependencies.clock) { @MainActor [weak self] in
      await self?.dependencies.lane.waitUntilStarted()
    }
    guard alive(run) else { return }
    guard ready else {
      run.discardToken()
      return showResult(run, .notReady)
    }
    let otherModal = dependencies.otherModalPresented
    await Self.awaitCondition { !otherModal() }
    guard alive(run), !Task.isCancelled else { return }
    try? await dependencies.clock.sleep(for: Self.presentationSettle)
    guard alive(run), !Task.isCancelled else { return }
    await proceed(run)
  }

  /// Capability check, confirmation, permission, re-check, redeem. Loops when the push server changed underneath.
  private func proceed(_ run: PairingRun) async {
    let store = dependencies.store
    /// The relationship the operator last agreed to; `nil` until the first confirmation.
    var agreed: PairingMode?
    while true {
      run.step = .checkingCapability
      guard let saved = store.server(run.server) else {
        run.discardToken()
        return showResult(run, .serverRemoved)
      }
      guard hasPush(run.server) else {
        run.discardToken()
        return showResult(run, .notSetUpPrecheck)
      }
      run.nickname = saved.nickname
      let mode = Self.mode(for: run.server, pushServer: locatedPushServer())
      if agreed == nil || (mode != agreed && mode != .fresh) {
        run.mode = mode
        run.step = .confirming(mode)
        let decision = await confirm(run, mode: mode, serverName: saved.nickname)
        guard alive(run) else { return }
        switch decision {
        case .declined:
          run.discardToken()
          return finish(run, .declined)
        case .confirmed(let name):
          run.confirmedName = name
          agreed = mode
        }
      } else {
        // The old push server went away: the operator's consent to enable push here still holds.
        agreed = mode
      }
      guard let confirmedMode = agreed, let name = run.confirmedName else { return }
      run.mode = confirmedMode

      run.step = .requestingPermission(confirmedMode)
      present(run, .permissionPending(PairingWorkingModel(phase: .waitingForPermission, serverName: saved.nickname)),
              dismissible: false)
      let permission = await requestPermission()
      guard alive(run) else { return }
      if permission.authorization == .denied || permission.isOff {
        run.discardToken()
        return showGuidance(run, serverName: saved.nickname)
      }

      guard store.server(run.server) != nil else {
        run.discardToken()
        return showResult(run, .serverRemoved)
      }
      guard hasPush(run.server) else {
        run.discardToken()
        return showResult(run, .notSetUpPrecheck)
      }
      let now = Self.mode(for: run.server, pushServer: locatedPushServer())
      if now != confirmedMode {
        if now == .fresh {
          agreed = .fresh
        } else {
          continue   // back to the confirmation with the new relationship
        }
      }
      guard let redeemMode = agreed else { return }
      run.mode = redeemMode
      dependencies.registrar.register()

      run.step = .redeeming(redeemMode)
      present(run, .working(PairingWorkingModel(phase: workingPhase(redeemMode), serverName: saved.nickname)),
              dismissible: false)
      let job = run.makeJob(displayName: name, mode: redeemMode, permission: permission)
      let interval = signposter.beginInterval("pairEnable")
      let result = await dependencies.lane.enqueue(.redeem(job))
      signposter.endInterval("pairEnable", interval)
      // A changed push server leaves the token untaken and held for the re-classification; every other result
      // ends its life here (a no-op when the lane took it).
      if result != .dropped(.pushServerChanged) { run.discardToken() }
      guard alive(run) else { return }
      switch result {
      case .redeem(let report):
        let released = report.oldReleased && report.outcome != .redeemed
          ? releasedName(redeemMode, serverName: saved.nickname) : nil
        return showResult(run, .redeem(report.outcome, registration: report.registration),
                          releasedServerName: released, oldServerWarning: report.oldServerMaySend)
      case .dropped(.pushServerChanged):
        continue
      case .dropped(.tokenWithdrawn):
        return finish(run, .superseded)
      case .dropped(.serverRemoved):
        return showResult(run, .serverRemoved)
      case .completed:
        assertionFailure("a redeem job returned .completed")
        return showResult(run, .redeem(.serverError, registration: nil))
      }
    }
  }

  /// Presents the confirmation and suspends until the operator answers (or the run is cancelled: `.declined`).
  private func confirm(_ run: PairingRun, mode: PairingMode, serverName: String) async
    -> PairingConfirmationModel.Decision {
    let suggested = run.confirmedName ?? DisplayName.sanitise(deviceModel: dependencies.deviceInfo.model)
    return await withCheckedContinuation { continuation in
      run.pendingDecision = continuation
      let model = PairingConfirmationModel(
        kind: confirmationKind(mode), serverName: serverName, displayName: suggested,
        decide: { [weak run] decision in run?.resolveDecision(decision) })
      present(run, .confirmation(model), dismissible: true)
    }
  }

  /// Reads the permission, asking once when it is not determined or only provisional. A refusal or a thrown error
  /// counts as denied.
  private func requestPermission() async -> PermissionSnapshot {
    let center = dependencies.center
    let before = await center.notificationSettings()
    var after = before
    var requested = false
    switch before.authorization {
    case .notDetermined, .provisional:
      requested = true
      let granted = (try? await center.requestAuthorization([.alert, .sound, .badge])) ?? false
      after = await center.notificationSettings()
      if !granted { after.authorization = .denied }
    case .denied, .authorized, .ephemeral:
      break
    }
    let label = after.authorization.logLabel
    PushLog.logger.info("push.permission authorization=\(label, privacy: .public) requested=\(requested, privacy: .public)")
    emit("push.permission authorization=\(label) requested=\(requested)")
    return after
  }

  /// The located push server, or `nil` when it is no longer saved (removal drops it).
  private func locatedPushServer() -> ServerID? {
    guard let id = dependencies.lane.pushServer, dependencies.store.server(id) != nil else { return nil }
    return id
  }

  /// `push` advertised, or no evidence either way. Only a compatible, server-too-old or client-too-old handshake
  /// says anything about `push`: a failed handshake records no capabilities, and then the redemption decides (a 405
  /// maps to "not set up").
  private func hasPush(_ id: ServerID) -> Bool {
    let store = dependencies.store
    if store.capabilities(of: id).contains(KnownCapability.push) { return true }
    switch store.server(id)?.lastHandshake?.outcome.known {
    case .compatible?, .serverTooOld?, .clientTooOld?: return false
    default: return true
    }
  }

  private func nickname(_ key: PushServerKey) -> String {
    dependencies.store.server(ServerID(key))?.nickname ?? String(localized: NotificationsStrings.pairingUnknownServer)
  }

  private func confirmationKind(_ mode: PairingMode) -> PairingConfirmationModel.Kind {
    switch mode {
    case .fresh: .enable
    case .repair: .repair
    case .move(let from): .move(fromName: nickname(from))
    }
  }

  private func workingPhase(_ mode: PairingMode) -> PairingWorkingModel.Phase {
    switch mode {
    case .fresh: .enabling
    case .repair: .repairing
    case .move(let from): .moving(fromName: nickname(from))
    }
  }

  private func releasedName(_ mode: PairingMode, serverName: String) -> String? {
    switch mode {
    case .fresh: nil
    case .repair: serverName
    case .move(let from): nickname(from)
    }
  }

  // MARK: Presentation and terminal steps

  private func present(_ run: PairingRun, _ content: PairingPresentation.Content, dismissible: Bool) {
    guard alive(run), !run.isHeadless, current === run else { return }
    presentation = PairingPresentation(id: run.id, content: content, isInteractivelyDismissible: dismissible)
  }

  private func showGuidance(_ run: PairingRun, serverName: String) {
    run.step = .permissionGuidance
    logOutcome(run, .permissionDenied)
    guard !run.isHeadless else { return finish(run, .permissionDenied) }
    let model = PermissionGuidanceModel(
      serverName: serverName, settingsURL: dependencies.deviceInfo.notificationSettingsURL,
      done: { [weak self, weak run] in
        guard let self, let run else { return }
        self.finish(run, .permissionDenied)
      })
    present(run, .permissionGuidance(model), dismissible: true)
  }

  private func showResult(_ run: PairingRun, _ end: PairingFlowEnd, releasedServerName: String? = nil,
                          oldServerWarning: String? = nil) {
    run.step = .showingResult(end)
    logOutcome(run, end)
    guard !run.isHeadless else { return finish(run, end) }
    let model = PairingResultModel(
      end: end, serverName: dependencies.store.server(run.server)?.nickname ?? run.nickname
        ?? String(localized: NotificationsStrings.pairingUnknownServer),
      displayName: run.confirmedName, releasedServerName: releasedServerName, oldServerWarning: oldServerWarning,
      done: { [weak self, weak run] in
        guard let self, let run else { return }
        self.finish(run, end)
      })
    present(run, .result(model), dismissible: true)
  }

  /// Every terminal transition: clears the presentation this run owns, logs the outcome once, clears `current` and
  /// starts the queued run if there is one.
  private func finish(_ run: PairingRun, _ end: PairingFlowEnd) {
    guard !run.isEnded else { return }
    run.isEnded = true
    run.step = .finished(end)
    run.discardToken()
    logOutcome(run, end)
    if presentation?.id == run.id { presentation = nil }
    guard current === run else { return }
    current = nil
    if let next = queued {
      queued = nil
      start(server: next.server, token: next.token)
    }
  }

  private func logOutcome(_ run: PairingRun, _ end: PairingFlowEnd) {
    guard !run.outcomeLogged else { return }
    run.outcomeLogged = true
    let id = run.server.raw.uuidString
    let mode = run.mode?.logLabel ?? "none"
    let outcome = end.logLabel
    if end.isInfoLevel {
      PushLog.logger.info("""
        push.pair.outcome server=\(id, privacy: .public) mode=\(mode, privacy: .public) \
        outcome=\(outcome, privacy: .public)
        """)
    } else {
      PushLog.logger.error("""
        push.pair.outcome server=\(id, privacy: .public) mode=\(mode, privacy: .public) \
        outcome=\(outcome, privacy: .public)
        """)
    }
    emit("push.pair.outcome server=\(id) mode=\(mode) outcome=\(outcome)")
  }

  /// Passes a rendered log line to the Debug test seam. The line never carries the token or the display name.
  private func emit(_ line: String) {
    #if DEBUG
    dependencies.logSink?(line)
    #endif
  }

  // MARK: Helpers

  /// Runs `work`, racing it against `limit` on `clock`. `true` when the work finished first; the loser is
  /// cancelled. A cancelled caller gets `false` as soon as the work or the sleep notices the cancellation.
  nonisolated static func withTimeout(_ limit: Duration, clock: any Clock<Duration>,
                                      _ work: @escaping @Sendable () async -> Void) async -> Bool {
    let finished = await Deadline.run(limit, clock: clock) { () async -> Bool in
      await work()
      return !Task.isCancelled
    }
    return finished == true
  }

  /// Suspends until `condition()` is true. Re-arms observation after every change, so `condition` must read only
  /// `@Observable` state. Returns at once when the task is cancelled.
  static func awaitCondition(_ condition: @escaping @MainActor () -> Bool) async {
    while !condition(), !Task.isCancelled {
      let signal = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
      withObservationTracking {
        _ = condition()
      } onChange: {
        signal.continuation.yield()
      }
      if condition() { break }
      await withTaskCancellationHandler {
        for await _ in signal.stream { break }
      } onCancel: {
        signal.continuation.finish()
      }
    }
  }
}

// MARK: - PairingSheetActions

extension PairingFlow: PairingSheetActions {
  func confirm(displayName: String) {
    guard case .confirmation(let model)? = presentation?.content else { return }
    model.displayName = displayName
    model.confirm()
  }

  func decline() {
    guard case .confirmation(let model)? = presentation?.content else { return }
    model.decline()
  }

  func finish() {
    switch presentation?.content {
    case .permissionGuidance(let model)?: model.done()
    case .result(let model)?: model.done()
    default: break
    }
  }
}

// MARK: - PairingDependencies

/// Everything the flow reads. Built at install from the store, the controller and the platform; tests build it from
/// stubs.
struct PairingDependencies {
  let store: ConnectionStore
  let lane: any PairingLane
  let center: any NotificationCenterClient
  let registrar: any RemoteRegistrar
  let deviceInfo: any DeviceInfo
  /// Drives the settle wait, the readiness bound and the dismiss fallback. Tests inject a test clock.
  let clock: any Clock<Duration>
  /// `true` while another app-level modal is up (the add flow or onboarding's confirmation). Must read only
  /// `@Observable` state, so the flow can observe it.
  let otherModalPresented: @MainActor () -> Bool
  #if DEBUG
  /// Test seam: receives each rendered log message as well as `Logger`. `nil` in the app.
  var logSink: (@MainActor (String) -> Void)? = nil
  #endif
}

// MARK: - PairingRun

/// One pairing attempt. Holds the token box privately; nothing else in the run is secret.
@MainActor
private final class PairingRun {
  let id = UUID()
  let server: ServerID
  private let box: PairingTokenBox
  var step: PairingStep = .awaitingReadiness
  /// The relationship being confirmed or redeemed; `nil` before the first classification.
  var mode: PairingMode?
  /// The trimmed name the operator confirmed, kept if the run returns to the confirmation.
  var confirmedName: String?
  /// The server's nickname, captured while it was saved, for a result after its removal.
  var nickname: String?
  var task: Task<Void, Never>?
  var pendingDecision: CheckedContinuation<PairingConfirmationModel.Decision, Never>?
  var isEnded = false
  /// The sheet was taken down while the redemption was on the wire: the run continues, its result is not shown.
  var isHeadless = false
  var outcomeLogged = false

  init(server: ServerID, token: PairingTokenBox) {
    self.server = server
    self.box = token
  }

  /// Committed exactly when the lane took the token. A committed run cannot be cancelled.
  var isCommitted: Bool { box.isTaken }

  func discardToken() { box.discard() }

  func makeJob(displayName: String, mode: PairingMode, permission: PermissionSnapshot) -> PairingRedeemJob {
    PairingRedeemJob(token: box, server: server, displayName: displayName, mode: mode, permission: permission)
  }

  func resolveDecision(_ decision: PairingConfirmationModel.Decision) {
    let continuation = pendingDecision
    pendingDecision = nil
    continuation?.resume(returning: decision)
  }

  /// Discards the token, answers a pending confirmation with `.declined`, and cancels the task unless the run is
  /// waiting on the lane (which then returns `.dropped(.tokenWithdrawn)`). Returns whether the caller should end the
  /// run now.
  func cancel() -> Bool {
    box.discard()
    if case .redeeming = step { return false }
    resolveDecision(.declined)
    task?.cancel()
    return true
  }
}

// MARK: - PairingStep

/// One run's position. Each value names what the run is waiting for.
enum PairingStep: Sendable, Equatable {
  /// Waiting for start-up and for other app modals to clear. Nothing presented.
  case awaitingReadiness
  /// Server saved and `push` advertised? Synchronous.
  case checkingCapability
  /// A confirmation is on screen, waiting for confirm or decline.
  case confirming(PairingMode)
  /// The system permission prompt is up, or the settings read is in progress.
  case requestingPermission(PairingMode)
  /// The permission guidance is on screen. The token is already discarded.
  case permissionGuidance
  /// The redeem job is queued or running on the lane.
  case redeeming(PairingMode)
  /// The result is on screen. The token is already discarded or spent.
  case showingResult(PairingFlowEnd)
  /// Terminal. The token is gone and nothing is presented by this run.
  case finished(PairingFlowEnd)
}

// MARK: - PairingFlowEnd

/// The terminal outcome of one run. Drives the result content and the `push.pair.outcome` log.
enum PairingFlowEnd: Sendable, Equatable {
  /// The value did not match the pairing-token pattern. Silent: no sheet.
  case invalidToken
  /// Replaced by a newer token, or withdrawn by a yield before commit. Silent.
  case superseded
  /// Start-up did not finish within the readiness bound.
  case notReady
  /// The server was removed from the saved list before the redemption ran.
  case serverRemoved
  /// The handshake lacks `push`. Shows the same text as `RedeemOutcome.notSetUp`.
  case notSetUpPrecheck
  /// The operator declined the confirmation. Silent after the sheet closes.
  case declined
  /// Permission off. The guidance was shown.
  case permissionDenied
  /// A redemption ran. `registration` is the first registration's outcome when `outcome == .redeemed`, else `nil`.
  case redeem(RedeemOutcome, registration: RegistrationOutcome?)

  /// The `outcome` field of `push.pair.outcome`. Stable, public in the log, never a secret.
  var logLabel: String {
    switch self {
    case .invalidToken: "invalidToken"
    case .superseded: "superseded"
    case .notReady: "notReady"
    case .serverRemoved: "serverRemoved"
    case .notSetUpPrecheck: "notSetUpPrecheck"
    case .declined: "declined"
    case .permissionDenied: "permissionDenied"
    case .redeem(let outcome, _): outcome.logLabel
    }
  }

  /// `push.pair.outcome` is info for these ends and error for the rest.
  var isInfoLevel: Bool {
    switch self {
    case .redeem(.redeemed, _), .declined, .superseded, .invalidToken: true
    default: false
    }
  }
}

extension RedeemOutcome {
  /// The case name: `redeemed`, `tokenRefused`, `capReached`, `rateLimited`, `pushUnavailable`, `notSetUp`,
  /// `unreachable`, `timedOut`, `serverError`, `storageFailed`.
  var logLabel: String {
    switch self {
    case .redeemed: "redeemed"
    case .tokenRefused: "tokenRefused"
    case .capReached: "capReached"
    case .rateLimited: "rateLimited"
    case .pushUnavailable: "pushUnavailable"
    case .notSetUp: "notSetUp"
    case .unreachable: "unreachable"
    case .timedOut: "timedOut"
    case .serverError: "serverError"
    case .storageFailed: "storageFailed"
    }
  }
}

extension PairingMode {
  /// `fresh`, `repair`, `move`. The `from` server is not logged with the mode.
  var logLabel: String {
    switch self {
    case .fresh: "fresh"
    case .repair: "repair"
    case .move: "move"
    }
  }
}

extension PermissionSnapshot.Authorization {
  /// The case name.
  var logLabel: String {
    switch self {
    case .notDetermined: "notDetermined"
    case .denied: "denied"
    case .authorized: "authorized"
    case .provisional: "provisional"
    case .ephemeral: "ephemeral"
    }
  }
}

// MARK: - Presentation

/// The one pairing sheet. `id` is the run's id, so swapping `content` does not re-present the sheet.
struct PairingPresentation: Identifiable {
  let id: UUID
  let content: Content

  enum Content {
    /// Enable, re-pair or move confirmation, chosen by `model.kind`.
    case confirmation(PairingConfirmationModel)
    /// A non-dismissible waiting state behind the system prompt.
    case permissionPending(PairingWorkingModel)
    /// The permission guidance.
    case permissionGuidance(PermissionGuidanceModel)
    /// A non-dismissible progress state while redeem and register run.
    case working(PairingWorkingModel)
    /// The result.
    case result(PairingResultModel)
  }

  /// `false` for `.permissionPending` and `.working`.
  var isInteractivelyDismissible: Bool

  /// The view input the sheet renders.
  @MainActor var sheetStep: PairingSheetStep {
    switch content {
    case .confirmation(let model): .confirm(model.sheetConfirmation)
    case .permissionPending(let model), .working(let model): .working(serverName: model.serverName)
    case .permissionGuidance: .permissionGuidance
    case .result(let model): .result(model.sheetResult)
    }
  }
}

/// The confirmation the operator answers. One class for all three kinds, so the display-name field and its
/// validation behave the same everywhere.
@MainActor @Observable
final class PairingConfirmationModel {
  enum Kind: Equatable {
    /// No push server yet.
    case enable
    /// Same server.
    case repair
    /// Another server.
    case move(fromName: String)
  }

  enum Decision: Equatable { case confirmed(displayName: String), declined }

  let kind: Kind
  /// The incoming server's nickname.
  let serverName: String
  /// The name the field started with.
  let suggestedDisplayName: String
  /// Editable.
  var displayName: String
  /// Inline problem for the field, or `nil`. Computed on the trimmed value.
  var problem: DisplayNameProblem? { DisplayName.validate(trimmedName) }
  var canConfirm: Bool { problem == nil }
  /// What is sent: `displayName` trimmed of whitespace and newlines.
  var trimmedName: String { displayName.trimmingCharacters(in: .whitespacesAndNewlines) }

  @ObservationIgnored private let decide: @MainActor (Decision) -> Void
  @ObservationIgnored private var answered = false

  init(kind: Kind, serverName: String, displayName: String, decide: @escaping @MainActor (Decision) -> Void) {
    self.kind = kind
    self.serverName = serverName
    self.suggestedDisplayName = displayName
    self.displayName = displayName
    self.decide = decide
  }

  /// Confirm. Ignored unless `canConfirm`. Resumes the run once.
  func confirm() {
    guard canConfirm, !answered else { return }
    answered = true
    decide(.confirmed(displayName: trimmedName))
  }

  /// Decline. Resumes the run once. Also called on swipe-down.
  func decline() {
    guard !answered else { return }
    answered = true
    decide(.declined)
  }

  /// The view input.
  var sheetConfirmation: PairingConfirmation {
    let viewKind: PairingConfirmation.Kind = switch kind {
    case .enable: .enable(server: serverName)
    case .repair: .repair(server: serverName)
    case .move(let fromName): .move(from: fromName, to: serverName)
    }
    return PairingConfirmation(kind: viewKind, suggestedDisplayName: suggestedDisplayName)
  }
}

/// A progress state.
struct PairingWorkingModel: Equatable {
  enum Phase: Equatable { case waitingForPermission, enabling, repairing, moving(fromName: String) }
  let phase: Phase
  let serverName: String
}

/// The guidance shown when permission is off. The token is already discarded when this exists.
@MainActor
struct PermissionGuidanceModel {
  let serverName: String
  /// The app's notification settings page; the button is hidden when `nil`.
  let settingsURL: URL?
  /// Closes the sheet and ends the run.
  let done: @MainActor () -> Void
}

/// The end-of-flow result, mapped to the view's `PairingResult` field by field.
@MainActor
struct PairingResultModel {
  let end: PairingFlowEnd
  let serverName: String
  /// The trimmed name the operator confirmed, or `nil` when the run ended before confirmation.
  let displayName: String?
  /// A move or re-pair whose old registration was released before a failed redemption: the released server.
  let releasedServerName: String?
  /// A move or re-pair whose unregister from the old server failed: that server's nickname.
  let oldServerWarning: String?
  let done: @MainActor () -> Void

  var pushNowOff: Bool { releasedServerName != nil }

  /// The view input.
  var sheetResult: PairingResult {
    let kind: PairingResultKind = switch end {
    case .redeem(let outcome, let registration): .redeem(outcome, registration: registration)
    case .serverRemoved: .serverRemoved
    case .notReady: .notReady
    case .notSetUpPrecheck: .redeem(.notSetUp, registration: nil)
    // These ends never produce a result; mapped defensively.
    case .invalidToken, .superseded, .declined, .permissionDenied: .redeem(.serverError, registration: nil)
    }
    return PairingResult(kind: kind, serverName: serverName, displayName: displayName ?? "",
                         releasedServerName: releasedServerName, oldServerWarning: oldServerWarning)
  }
}
