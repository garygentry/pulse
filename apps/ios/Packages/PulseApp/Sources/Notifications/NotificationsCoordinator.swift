import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import Observation
import PulseKit

/// The notifications module's single entry object: start-up, scene hooks, APNs callbacks, status and the sheets.
///
/// Concurrency: `@MainActor @Observable`. Push state changes only inside `PushController`; the coordinator reads it,
/// forwards operator actions to it, and owns the start-up order. Built by `NotificationsModule.install`.
@MainActor @Observable
public final class NotificationsCoordinator: APNsTokenSink {
  // MARK: Public

  /// The device identity for other features (server, device id, status).
  public let identity: DeviceIdentityProvider

  /// The resolved status, evaluated at `evaluatedAt`.
  public var status: NotificationStatus { StatusResolver.resolve(statusInputs) }

  /// The Settings tab's attention mark while the status is a problem, else `nil`.
  public var settingsIndicator: SectionIndicator? {
    status.isProblem ? .attention(NotificationsStrings.indicatorAttention) : nil
  }

  /// The pairing sheets (enable, move, re-pair, permission guidance, result) are up.
  public var isPresentingPairingModal: Bool { pairing.presentation != nil }

  /// A pairing sheet or the payload-only sheet is up. The app holds routes while this is true.
  public var isPresentingModal: Bool { isPresentingPairingModal || isPresentingPayloadSheet }

  /// Read-only, so the app target's Debug start-up can pass it to the debug seed.
  @ObservationIgnored public let platform: NotificationsPlatform

  /// Called once per process, when start-up knows the push identity and before it re-sets the notification categories,
  /// so a category contributor can settle its actions first. Runs on every kind of launch, including a background
  /// refresh. Set by the module that owns the contributor.
  @ObservationIgnored public var identityDidLoad: (@MainActor () -> Void)?

  // MARK: Internal state for the views

  var pushServerID: ServerID? { controller.server?.id }
  var pairingRecord: PairingRecord? { controller.record }
  private(set) var permission: PermissionSnapshot?
  var defaults: PushDefaults { pushDefaultsStore.value }
  var isTurningOff: Bool { controller.turnOffPending }
  var buildEnvironment: PushEnvironment { platform.environment }
  var pairingActions: any PairingSheetActions { pairing }

  // MARK: Internal

  private(set) var isStarted = false
  /// Last known `push` per saved server, from session-outcome handshakes only.
  private(set) var pushCapability: [ServerID: Bool] = [:]
  /// The status `now`.
  private(set) var evaluatedAt: Date
  @ObservationIgnored private(set) var isForeground = false
  /// Servers whose credential could not be read at locate time; retried at activation.
  @ObservationIgnored var locateUnreadable: Set<ServerID> = []
  /// The single start-up run; a second caller awaits it.
  @ObservationIgnored private var startTask: Task<Void, Never>?
  /// `sceneBecameActive()` arrived before start-up finished; its body runs at the end of `start()`.
  @ObservationIgnored var pendingActivation = false
  /// The removed notice was posted in this process.
  @ObservationIgnored var removedNoticePosted = false
  /// The status last published as `.statusChanged`.
  @ObservationIgnored private var lastPublishedStatus: NotificationStatus?
  /// The previous capability sample per saved server, to tell a new handshake from a repeat.
  @ObservationIgnored var lastCapabilitySample: [ServerID: CapabilitySample] = [:]
  /// The handshake that last requested a capability return, so one handshake gives at most one PUT.
  @ObservationIgnored var capabilityReturnHandshake: Date?

  var pushEpochs: [PushEpoch] { pushDefaultsStore.value.epochs }
  var apnsTokenSuffix: String { PushLog.tokenSuffix(controller.apnsTokenHex) }
  func hasPushCapability(_ server: ServerID) -> Bool { pushCapability[server] ?? false }
  func reportCredentialRejected(for server: ServerID) { controller.perform(.revoked(server)) }

  // MARK: Collaborators

  @ObservationIgnored let controller: PushController
  @ObservationIgnored let store: ConnectionStore
  @ObservationIgnored let pushDefaultsStore: PushDefaultsStore
  @ObservationIgnored let notices: NoticeCenter
  @ObservationIgnored let background: BackgroundRefresh
  @ObservationIgnored let pairing: PairingFlow
  @ObservationIgnored let categories: CategoryRegistrar
  @ObservationIgnored let tapRouter: TapRouter
  @ObservationIgnored let badge: BadgeController
  @ObservationIgnored var responseBuffer: PendingResponseBuffer?
  /// In registration order. The first that claims an identifier handles it.
  @ObservationIgnored var actionResponders: [any NotificationActionResponder] = []
  /// In registration order. The first that claims a tap routes it.
  @ObservationIgnored var localNoticeRouters: [any LocalNoticeRouter] = []
  /// Set by `adopt(actions:)`.
  @ObservationIgnored var actionGate: ActionResponseGate?

  init(identity: DeviceIdentityProvider, controller: PushController, store: ConnectionStore,
       pushDefaultsStore: PushDefaultsStore, notices: NoticeCenter, platform: NotificationsPlatform,
       background: BackgroundRefresh, pairing: PairingFlow, categories: CategoryRegistrar, tapRouter: TapRouter,
       badge: BadgeController) {
    self.identity = identity
    self.controller = controller
    self.store = store
    self.pushDefaultsStore = pushDefaultsStore
    self.notices = notices
    self.platform = platform
    self.background = background
    self.pairing = pairing
    self.categories = categories
    self.tapRouter = tapRouter
    self.badge = badge
    evaluatedAt = platform.wallClock()
  }

  /// Upper bound on waiting for the saved server list to load at start-up.
  static let storeLoadBound: Duration = .seconds(5)
}

// MARK: - Start-up

extension NotificationsCoordinator {
  /// Locates the pairing, seeds the epoch log, cleans up leftovers, marks readiness and starts delivery. Idempotent: a
  /// second caller waits for the first run. Never throws; Keychain failures surface as unreadable or a storage fault.
  public func start() async {
    if let startTask {
      await startTask.value
      return
    }
    let task = Task { @MainActor in await self.runStart() }
    startTask = task
    await task.value
  }

  private func runStart() async {
    // 1. The saved list, bounded.
    if !store.isLoaded {
      let loaded = await Deadline.run(Self.storeLoadBound, clock: platform.clock) { [store] in
        await Self.waitUntilLoaded(store)
        return true
      }
      if loaded == nil { PushLog.storeFault("locate.timeout", nil) }
    }

    // 2. Locate, over the persisted defaults as they are now (a Debug seed writes them after install).
    pushDefaultsStore.reload()
    let result = controller.pairingStore.locate(in: store.servers)
    locateUnreadable = Set(result.unreadable)
    var located = result.located
    let key = located.map { PushServerKey($0.server.id) }

    // 3. Seed (a reinstall leaves an empty log) and reconcile a pairing that outlived its epoch.
    let wasEmpty = pushDefaultsStore.value.epochs.isEmpty
    pushDefaultsStore.update { $0.epochs = PushEpochLog.seeded($0.epochs, current: key) }
    var cleanUp = result.orphans
    if let key, !wasEmpty, pushDefaultsStore.value.epochs.last?.server != key {
      PushLog.storeFault("reconcile.leftover", nil)
      cleanUp.append(ServerID(key))
      located = nil
    }

    // 4. Orphans and leftovers: a best-effort DELETE with a readable credential, then the attachments.
    if !cleanUp.isEmpty {
      controller.lane.enqueue { [weak self] in await self?.deleteLeftovers(cleanUp) }
    }

    // 5. Debug readiness delay: held before readiness is marked, so the tap hold can expire meanwhile.
    #if DEBUG
    if let delay = platform.debugStartDelay { try? await platform.clock.sleep(for: delay) }
    #endif

    // 6. Adopt the located pairing, then release the pairing flow's readiness wait.
    if let located {
      let key = PushServerKey(located.server.id)
      let suspended = located.record.capabilitySuspended
      await controller.lane.run { [controller] in
        var ticket = Ticket(generation: controller.machine.generation)
        await controller.dispatch(.located(key, suspended: suspended), ticket: &ticket, op: "start")
      }
    }
    controller.markStarted()

    // 7. Permission.
    let snapshot = await platform.center.notificationSettings()
    permission = snapshot
    let label = snapshot.authorization.logLabel
    PushLog.logger.info("push.permission authorization=\(label, privacy: .public) requested=false")

    // 8. Notices live in memory only: re-post what is still pending.
    postRemovedNoticeIfPending()
    for warning in pushDefaultsStore.value.pendingWarnings {
      notices.post(NotificationNotices.oldServerMaySend(warning))
    }

    // 9. APNs: register when paired, and compare a token that arrived before start-up.
    if controller.server != nil {
      platform.registrar.register()
      if let token = controller.apnsToken, let record = controller.record,
         controller.apnsTokenHex != record.confirmedApnsTokenHex {
        controller.perform(.tokenChanged(token))
      }
    }

    // 10. Capabilities.
    applyCapabilitySample(sampleCapabilities())

    // 11. Ready.
    isStarted = true
    evaluatedAt = platform.wallClock()
    refreshIdentity()
    identityDidLoad?()

    // 12. Delivery.
    await deliveryDidStart()

    // 13. An activation that arrived early.
    if pendingActivation {
      pendingActivation = false
      sceneBecameActive()
    }
  }

  /// One lane job: for each server, a best-effort DELETE with its credential when readable, then delete its
  /// attachments. Logged by the unregister log; never surfaced.
  func deleteLeftovers(_ servers: [ServerID]) async {
    for id in servers {
      let credential = try? controller.pairingStore.credential(for: id)
      if let credential, let saved = store.server(id) {
        do {
          try await store.makeClient(for: saved.baseURL).deleteDevice(credential: credential)
          controller.logUnregister(id, cause: "reconcile", outcome: "ok")
        } catch {
          controller.logUnregister(id, cause: "reconcile", outcome: RefusalMapping.registrationOutcome(error).logName)
        }
      }
      controller.pairingStore.deleteAll(for: id)
    }
  }

  /// Returns once `store.isLoaded`, or when the calling task is cancelled.
  private static func waitUntilLoaded(_ store: ConnectionStore) async {
    while !store.isLoaded, !Task.isCancelled {
      let gate = OneShotGate()
      await withTaskCancellationHandler {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
          gate.continuation = continuation
          withObservationTracking { _ = store.isLoaded } onChange: {
            Task { @MainActor in gate.open() }
          }
          if store.isLoaded || Task.isCancelled { gate.open() }
        }
      } onCancel: {
        Task { @MainActor in gate.open() }
      }
    }
  }
}

/// Resumes a stored continuation at most once.
@MainActor
private final class OneShotGate {
  var continuation: CheckedContinuation<Void, Never>?
  func open() {
    continuation?.resume()
    continuation = nil
  }
}

// MARK: - Scene hooks and background

extension NotificationsCoordinator {
  /// The scene became active. Before start-up finishes it is remembered and run at the end of `start()`.
  public func sceneBecameActive() {
    isForeground = true
    guard isStarted else {
      pendingActivation = true
      return
    }
    evaluatedAt = platform.wallClock()
    Task { @MainActor in
      let snapshot = await platform.center.notificationSettings()
      permission = snapshot
      refreshIdentity()
    }
    if !locateUnreadable.isEmpty { relocate() }
    controller.retryUndeleted()
    if let reason = activationRefreshReason() {
      controller.requestRefresh(reason, origin: .activation)
    }
    postRemovedNoticeIfPending()
    badge.sceneBecameActive()
  }

  /// The reason for the one refresh an activation may request; first match wins. `nil` while suspended or off.
  func activationRefreshReason() -> RefreshReason? {
    guard let record = controller.record, !record.capabilitySuspended else { return nil }
    if record.lastRefreshFailed || record.lastError != nil || record.confirmedPreferences == nil { return .retry }
    if record.needsRefresh { return .environmentUnknown }
    if let hex = controller.apnsTokenHex, hex != record.confirmedApnsTokenHex { return .tokenChanged }
    let last = record.lastRefreshAt ?? record.registeredAt ?? .distantPast
    if platform.wallClock().timeIntervalSince(last) > Timing.pushActivationRefresh.pushSeconds { return .activation }
    return nil
  }

  /// The scene went to the background: schedule the next background refresh and stop a badge read in flight.
  public func sceneEnteredBackground() {
    isForeground = false
    background.submitNext(lastRefreshAt: controller.record.map { $0.lastRefreshAt ?? platform.wallClock() })
    badge.sceneEnteredBackground()
  }

  /// A background refresh launch: one registration refresh when paired and not suspended. The task completes exactly
  /// once, on success, skip or expiry. A run's outcome is never a status; it shows only as the last run time.
  public func handleBackgroundRefresh(_ task: any BackgroundRefreshTask) async {
    let run = BackgroundRun(task)
    task.setExpirationHandler { [weak self] in Task { @MainActor in self?.backgroundExpired(run) } }
    await store.start()
    await start()
    guard !run.isDone else { return }
    guard let record = controller.record, !record.capabilitySuspended else {
      PushLog.logger.info("push.bg.run outcome=\("skipped", privacy: .public)")
      background.submitNext(lastRefreshAt: controller.record?.lastRefreshAt)
      run.complete(success: true)
      return
    }
    let startedAt = platform.wallClock()
    controller.requestRefresh(.background, origin: .activation)
    await controller.lane.drain()
    guard !run.isDone else { return }
    let ok = (controller.record?.lastRefreshAt).map { $0 >= startedAt } ?? false
    pushDefaultsStore.update { [platform] in $0.lastBackgroundRunAt = platform.wallClock() }
    background.submitNext(lastRefreshAt: controller.record?.lastRefreshAt)
    let outcome = ok ? "refreshed" : "failed"
    PushLog.logger.info("push.bg.run outcome=\(outcome, privacy: .public)")
    run.complete(success: ok)
  }

  /// The system is ending the background run: cancel the running job and complete the task unsuccessfully.
  func backgroundExpired(_ run: BackgroundRun) {
    guard !run.isDone else { return }
    controller.lane.cancelCurrent()
    pushDefaultsStore.update { [platform] in $0.lastBackgroundRunAt = platform.wallClock() }
    background.submitNext(lastRefreshAt: controller.record?.lastRefreshAt)
    PushLog.logger.info("push.bg.run outcome=\("expired", privacy: .public)")
    run.complete(success: false)
  }

  /// Locates again after a Keychain read failed at start-up, adopting a pairing that is now readable.
  func relocate() {
    let result = controller.pairingStore.locate(in: store.servers)
    locateUnreadable = Set(result.unreadable)
    var cleanUp = result.orphans
    defer {
      if !cleanUp.isEmpty { controller.lane.enqueue { [weak self] in await self?.deleteLeftovers(cleanUp) } }
    }
    guard controller.server == nil, let located = result.located else { return }
    let key = PushServerKey(located.server.id)
    let wasEmpty = pushDefaultsStore.value.epochs.isEmpty
    pushDefaultsStore.update { $0.epochs = PushEpochLog.seeded($0.epochs, current: key) }
    if !wasEmpty, pushDefaultsStore.value.epochs.last?.server != key {
      PushLog.storeFault("reconcile.leftover", nil)
      cleanUp.append(located.server.id)
      return
    }
    let suspended = located.record.capabilitySuspended
    controller.lane.enqueue { [weak self] in
      guard let self else { return }
      var ticket = Ticket(generation: controller.machine.generation)
      await controller.dispatch(.located(key, suspended: suspended), ticket: &ticket, op: "relocate")
      platform.registrar.register()
      refreshIdentity()
    }
  }
}

// MARK: - APNs callbacks

extension NotificationsCoordinator {
  /// Kept in memory only. After start-up, a token that differs from the confirmed one requests one refresh.
  public func didReceiveAPNsToken(_ token: Data) {
    let hex = PushController.hex(token)
    let changed = hex != controller.apnsTokenHex
    controller.setAPNsToken(token, hex: hex)
    let suffix = PushLog.tokenSuffix(hex)
    PushLog.logger.info("push.apns.token tokenSuffix=\(suffix, privacy: .public) changed=\(changed, privacy: .public)")
    controller.tokenWaiter.deliver(token)
    guard isStarted, let record = controller.record, hex != record.confirmedApnsTokenHex else { return }
    controller.perform(.tokenChanged(token))
  }

  /// Records nothing by itself: only a registration that needed the token records `apnsUnavailable`.
  public func didFailAPNs(_ error: any Error) {
    let ns = error as NSError
    let domain = ns.domain
    let code = ns.code
    PushLog.logger.error("push.apns.failed domain=\(domain, privacy: .public) code=\(code, privacy: .public)")
    controller.tokenWaiter.deliver(nil)
  }
}

// MARK: - Status and identity

extension NotificationsCoordinator {
  var statusInputs: StatusInputs {
    let r = controller.record
    let hardCodes: Set<RegistrationErrorCode> = [.apnsUnavailable, .storage]
    let redeeming: Bool = if case .redeeming = controller.machine.phase { true } else { false }
    let tokenHex = controller.apnsTokenHex
    return StatusInputs(
      hasPairing: controller.server != nil && r != nil,
      permission: permission,
      capabilitySuspended: r?.capabilitySuspended ?? false,
      neverRegistered: r?.confirmedPreferences == nil,
      registrationInFlight: controller.coalescer.isBusy || controller.machine.phase == .registering || redeeming,
      hardFailure: controller.storageFault || (r?.lastError.map { hardCodes.contains($0.code) } ?? false),
      tokenUnconfirmed: r.map { tokenHex != nil && tokenHex != $0.confirmedApnsTokenHex && $0.lastRefreshFailed }
        ?? false,
      lastRefreshAt: r?.lastRefreshAt,
      registeredAt: r?.registeredAt,
      // Pending only once a confirmed set exists to differ from (during setup the status is settingUp).
      preferencesPending: r.map { $0.confirmedPreferences != nil && $0.preferences != $0.confirmedPreferences }
        ?? false,
      removedNoticePending: pushDefaultsStore.value.pendingRemovedNotice != nil,
      now: evaluatedAt)
  }

  /// Re-evaluates the status, updates the identity and publishes `.statusChanged` when the status changed (not while
  /// push is off with no identity).
  func refreshIdentity() {
    evaluatedAt = platform.wallClock()
    let current = status
    identity.update(makeIdentity(server: controller.server, record: controller.record, status: current))
    guard current != lastPublishedStatus else { return }
    lastPublishedStatus = current
    if identity.identity != nil || current != .off {
      identity.publish(.statusChanged(current))
    }
  }

  /// A permission snapshot became known elsewhere (from a pairing run).
  func notePermission(_ snapshot: PermissionSnapshot) {
    permission = snapshot
    refreshIdentity()
  }
}

// MARK: - Actions

extension NotificationsCoordinator {
  /// Turns push off after the view confirmed. Returns once the job is queued; `isTurningOff` stays true until it ends.
  func turnOff() {
    guard controller.record != nil, !controller.turnOffPending else { return }
    controller.markTurnOffPending(true)
    controller.lane.enqueue { [controller] in
      _ = await controller.runTurnOff()
      controller.markTurnOffPending(false)
    }
  }

  /// Saves the preferences locally at once and requests one refresh. Ignored while suspended or unchanged.
  func setPreferences(_ preferences: NotificationPreferences) {
    guard let record = controller.record, !record.capabilitySuspended, record.preferences != preferences else { return }
    controller.perform(.setPreferences(preferences))
  }
}

// MARK: - Notices

extension NotificationsCoordinator {
  /// Posts the removed notice once per process while it is pending.
  func postRemovedNoticeIfPending() {
    guard let notice = pushDefaultsStore.value.pendingRemovedNotice, !removedNoticePosted else { return }
    removedNoticePosted = true
    notices.post(NotificationNotices.removed(notice, onDismiss: { [weak self] in self?.acknowledgeRemovedNotice() }))
  }

  /// Removes a persisted warning and its banner.
  func dismissWarning(id: UUID) {
    pushDefaultsStore.update { $0.pendingWarnings.removeAll { $0.id == id } }
    notices.dismiss(id: NotificationNotices.warningID(id))
    refreshIdentity()
  }

  /// The operator saw the removed notice: the status leaves `removedByServer`.
  func acknowledgeRemovedNotice() {
    pushDefaultsStore.update { $0.pendingRemovedNotice = nil }
    notices.dismiss(id: PushController.removedNoticeID)
    removedNoticePosted = false
    refreshIdentity()
  }
}

// MARK: - Sheets and settings URL

extension NotificationsCoordinator {
  /// One sheet at a time. Pairing wins over the payload-only sheet: it is operator-initiated and not dismissible
  /// mid-redeem.
  var presentedSheet: NotificationsSheet? {
    if let p = pairing.presentation { return .pairing(p.sheetStep) }
    if let content = tapRouter.payload { return .payload(content) }
    return nil
  }

  /// The operator dismissed the presented sheet. Idempotent: routes only to a sheet still presented now, so a call
  /// after code already cleared the sheet changes nothing.
  func sheetDismissed() {
    if pairing.presentation != nil {
      pairing.presentationSwipedAway()
    } else if tapRouter.payload != nil {
      tapRouter.operatorDismissed()
    }
  }

  /// The pairing sheet finished its dismissal animation: runs continuations waiting behind it.
  func pairingSheetDidDismiss() { pairing.presentationDidDismiss() }

  /// Takes the pairing sheet down before `deliver` runs (for example a new connect link).
  public func yieldPairing(then deliver: @escaping @MainActor () -> Void) {
    pairing.yield(then: deliver)
  }

  /// The app's notification settings, falling back to `app-settings:`.
  var notificationSettingsURL: URL {
    platform.deviceInfo.notificationSettingsURL ?? URL(string: "app-settings:")!
  }
}

// MARK: - Capabilities

extension NotificationsCoordinator {
  /// The latest handshake evidence for one saved server.
  struct CapabilitySample: Equatable, Sendable {
    var id: ServerID
    /// `nil` when the latest handshake is not a session outcome.
    var hasPush: Bool?
    /// A new handshake is a new signal.
    var handshakeAt: Date?
  }

  /// Arms capability observation. Called once by `install`.
  func observeCapabilities() {
    let sample = withObservationTracking { sampleCapabilities() } onChange: { [weak self] in
      Task { @MainActor in self?.observeCapabilities() }
    }
    applyCapabilitySample(sample)
  }

  /// Evidence only from session-outcome handshakes.
  func sampleCapabilities() -> [CapabilitySample] { Self.capabilitySamples(of: store.servers) }

  /// One sample per server, from its latest handshake.
  static func capabilitySamples(of servers: [SavedServer]) -> [CapabilitySample] {
    servers.map { s in
      let h = s.lastHandshake
      let evidence: Bool? = switch h?.outcome {
      case .known(.compatible)?, .known(.serverTooOld)?, .known(.clientTooOld)?:
        h?.capabilities.contains(KnownCapability.push)
      default: nil
      }
      return CapabilitySample(id: s.id, hasPush: evidence, handshakeAt: h?.at)
    }
  }

  /// Records the evidence per server, then acts for the push server: a lost capability suspends push, a newer
  /// handshake that shows it again resumes it (at most one PUT per handshake), and a push server that vanished from
  /// the list without a removal ends push locally.
  func applyCapabilitySample(_ sample: [CapabilitySample]) {
    var next: [ServerID: Bool] = [:]
    for s in sample { next[s.id] = s.hasPush ?? pushCapability[s.id] ?? false }
    if next != pushCapability { pushCapability = next }
    let previous = lastCapabilitySample
    lastCapabilitySample = Dictionary(sample.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    guard let key = controller.machine.server else { return }
    let id = ServerID(key)
    guard let current = sample.first(where: { $0.id == id }) else {
      if !store.pendingRemovals.contains(id) {
        controller.lane.enqueue { [controller] in await controller.finishVanished(key) }
      }
      return
    }
    let suspended = controller.record?.capabilitySuspended ?? false
    switch current.hasPush {
    case false?:
      if !suspended { controller.perform(.capabilityChanged(id, hasPush: false)) }
    case true?:
      guard suspended, let at = current.handshakeAt, at != capabilityReturnHandshake else { return }
      guard let before = previous[id]?.handshakeAt, at > before else { return }
      capabilityReturnHandshake = at
      controller.perform(.capabilityChanged(id, hasPush: true))
    case nil:
      break
    }
  }
}
