import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit

// MARK: - PushLane

/// A FIFO queue of main-actor jobs run strictly one at a time.
///
/// The same pattern as ConnectionStore's internal serial lane: an `AsyncStream` of jobs consumed by one worker task,
/// with a synchronous `enqueue`, so two calls made in sequence on the main actor run in that order. Each job runs as
/// its own task, stored in `current`, so background expiration can cancel the running job without touching the queue.
///
/// Cancellation: once a job starts it runs to the end, even if the task that enqueued it is cancelled. Only
/// `cancelCurrent()` cancels a job, and then only the running one.
@MainActor
final class PushLane {
  typealias Job = @MainActor @Sendable () async -> Void

  private let continuation: AsyncStream<Job>.Continuation
  private var worker: Task<Void, Never>?
  /// The running job.
  private(set) var current: Task<Void, Never>?
  /// Jobs enqueued and not finished, the running one included.
  private(set) var depth = 0

  init() {
    let (stream, continuation) = AsyncStream.makeStream(of: Job.self, bufferingPolicy: .unbounded)
    self.continuation = continuation
    worker = Task { @MainActor [weak self] in
      for await job in stream {
        let task = Task { @MainActor in await job() }
        self?.current = task
        await task.value
        self?.current = nil
        self?.depth -= 1
      }
    }
  }

  isolated deinit {
    continuation.finish()
    worker?.cancel()
  }

  /// Enqueues without waiting. Synchronous, so calls made in sequence on the main actor run in that order.
  func enqueue(_ job: @escaping Job) {
    depth += 1
    if case .terminated = continuation.yield(job) { preconditionFailure("PushLane used after deinit") }
  }

  /// Enqueues `body` and waits for its result. Once the job starts it always runs to the end, even if the caller is
  /// cancelled; the caller still receives the result.
  func run<T: Sendable>(_ body: @escaping @MainActor @Sendable () async -> T) async -> T {
    await withCheckedContinuation { (cont: CheckedContinuation<T, Never>) in
      enqueue { cont.resume(returning: await body()) }
    }
  }

  /// Waits for every job enqueued before this call.
  func drain() async { await run {} }

  /// Cancels the running job (background expiration). Queued jobs are unaffected.
  func cancelCurrent() { current?.cancel() }
}

// MARK: - Ticket

/// The generation a lane job captured at entry. A job whose ticket is no longer current was fenced by a removal.
struct Ticket: Sendable, Equatable { var generation: UInt64 }

// MARK: - RefreshCoalescer

/// At most one registration in flight, plus at most one follow-up.
struct RefreshCoalescer: Sendable, Equatable {
  enum Origin: Sendable { case activation, demand }
  enum Decision: Sendable, Equatable { case enqueue, absorbed, followUp, skipped }

  /// A PUT is executing (between `began` and `finished`).
  private(set) var inFlight = false
  /// A `.refresh` job is enqueued and has not started.
  private(set) var queued = false
  /// The latest reason requested during flight; `nil` means no follow-up.
  private(set) var followUpReason: RefreshReason?

  var followUpNeeded: Bool { followUpReason != nil }
  var isBusy: Bool { inFlight || queued }

  /// Decides what a refresh request does. Activation-origin requests are skipped while anything is in flight or
  /// queued; demand-origin requests become the (single) follow-up during flight, latest reason winning, and are
  /// absorbed by a queued job, which reads the latest values at send time.
  mutating func request(_ reason: RefreshReason, origin: Origin) -> Decision {
    switch origin {
    case .activation:
      if inFlight || queued { return .skipped }
      queued = true
      return .enqueue
    case .demand:
      if inFlight { followUpReason = reason; return .followUp }
      if queued { return .absorbed }
      queued = true
      return .enqueue
    }
  }

  /// The queued `.refresh` job has started.
  mutating func dequeued() { queued = false }
  /// A registration PUT is starting.
  mutating func began() { inFlight = true }

  /// Any outcome, including a drop. Returns the follow-up reason, which is then marked queued; the caller enqueues
  /// exactly one `.refresh(reason)`.
  mutating func finished() -> RefreshReason? {
    inFlight = false
    guard let reason = followUpReason else { return nil }
    followUpReason = nil
    queued = true
    return reason
  }
}

// MARK: - TokenWaiter

/// Waiters for the next APNs token. Resumed by the token callbacks or by the timeout.
@MainActor
final class TokenWaiter {
  private var waiters: [UUID: CheckedContinuation<Data?, Never>] = [:]
  private var timers: [UUID: Task<Void, Never>] = [:]
  private let clock: any Clock<Duration>

  init(clock: any Clock<Duration>) { self.clock = clock }

  /// The number of callers currently waiting.
  var waiterCount: Int { waiters.count }

  /// The token, or `nil` after `limit` or on failure. Each waiter resumes exactly once.
  func wait(_ limit: Duration) async -> Data? {
    let id = UUID()
    return await withCheckedContinuation { cont in
      waiters[id] = cont
      timers[id] = Task { @MainActor [weak self, clock] in
        do { try await clock.sleep(for: limit) } catch { return }
        self?.resume(id, with: nil)
      }
    }
  }

  /// Resumes every current waiter with `token` (`nil` for a registration failure).
  func deliver(_ token: Data?) {
    for id in Array(waiters.keys) { resume(id, with: token) }
  }

  private func resume(_ id: UUID, with token: Data?) {
    timers.removeValue(forKey: id)?.cancel()
    waiters.removeValue(forKey: id)?.resume(returning: token)
  }
}

// MARK: - PushController

/// Runs every push-state change one at a time. Drives `RegistrationMachine.reduce` and executes its effects in order.
///
/// Push state changes in exactly three places: a lane job (one at a time, FIFO), `applyPreferences` (synchronous),
/// and the removal fence. Each record read-modify-write is one synchronous main-actor segment, and a job that finds
/// the generation changed after an `await` stops without writing anything.
@MainActor @Observable
final class PushController {
  /// Written only by `dispatch` and the removal fence.
  private(set) var machine: PushState = .initial
  /// The push server's saved entry; `nil` when push is off. Kept in step with `machine.server`.
  private(set) var server: SavedServer?
  /// In-memory mirror of the Keychain record for `server`, refreshed on every write.
  private(set) var record: PairingRecord?
  /// A record write failed and no later write succeeded. Forces `registrationFailed`.
  private(set) var storageFault = false
  private(set) var coalescer = RefreshCoalescer()
  /// Lowercase hex of the latest APNs token. In memory only, never persisted, never logged in full.
  private(set) var apnsTokenHex: String?
  /// True while a turn-off job is queued or running.
  private(set) var turnOffPending = false
  @ObservationIgnored private(set) var apnsToken: Data?
  @ObservationIgnored private(set) var isStarted = false

  @ObservationIgnored let lane = PushLane()
  @ObservationIgnored let tokenWaiter: TokenWaiter
  @ObservationIgnored let pairingStore: PairingStore
  @ObservationIgnored let pushDefaultsStore: PushDefaultsStore
  @ObservationIgnored let store: ConnectionStore
  @ObservationIgnored let notices: NoticeCenter
  @ObservationIgnored let platform: NotificationsPlatform
  @ObservationIgnored let background: BackgroundRefresh
  /// Servers being removed: jobs for them drop at entry.
  @ObservationIgnored var removing: Set<PushServerKey> = []
  /// Servers whose attachments could not be deleted; retried later.
  @ObservationIgnored private(set) var undeleted: Set<PushServerKey> = []
  /// Nicknames remembered for servers being removed, for a warning recorded after the entry is gone.
  @ObservationIgnored var removalNickname: [PushServerKey: String] = [:]
  /// Callers of `waitUntilStarted()` waiting for `markStarted()`.
  @ObservationIgnored private var startWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
  /// The report of the redeem job in progress, or `nil`.
  @ObservationIgnored private var redeemReport: RedeemReportBuilder?
  @ObservationIgnored var hooks = Hooks()

  /// The removed notice's id.
  static let removedNoticeID = NotificationNotices.removedID

  struct Hooks {
    /// Controller state changed: recompute identity and status.
    var changed: @MainActor () -> Void = {}
    /// Publish an identity change. Called after the credential is deleted.
    var published: @MainActor (DeviceIdentityChange) -> Void = { _ in }
    /// Removes delivered notifications, ends the tap handoff and clears the badge.
    var cleanUp: @MainActor () async -> Void = {}
    /// A permission snapshot became known (from a pairing job).
    var permissionObserved: @MainActor (PermissionSnapshot) -> Void = { _ in }
    /// Whether the scene is in the foreground (for the removed notice).
    var isForeground: @MainActor () -> Bool = { true }
    /// Posts the removed notice now; bound by the coordinator, which posts it once per process.
    var postRemovedNotice: @MainActor () -> Void = {}
  }

  init(store: ConnectionStore, pairingStore: PairingStore, pushDefaultsStore: PushDefaultsStore, notices: NoticeCenter,
       platform: NotificationsPlatform, background: BackgroundRefresh) {
    self.store = store
    self.pairingStore = pairingStore
    self.pushDefaultsStore = pushDefaultsStore
    self.notices = notices
    self.platform = platform
    self.background = background
    tokenWaiter = TokenWaiter(clock: platform.clock)
  }
}

// MARK: - Operations

/// A lane job. Removal is not a case: it runs outside the lane so it never waits behind a PUT.
enum PushOperation: Sendable {
  /// From the pairing flow after confirmation and permission.
  case redeem(PairingRedeemJob)
  case refresh(RefreshReason)
  /// Applied synchronously, never queued; requests a refresh.
  case setPreferences(NotificationPreferences)
  /// A credential refusal observed outside a PUT.
  case revoked(ServerID)
  case capabilityChanged(ServerID, hasPush: Bool)
  /// Applied synchronously: requests a `.tokenChanged` refresh.
  case tokenChanged(Data)
  /// The operator confirmed turning push off.
  case turnOff

  var logName: String {
    switch self {
    case .redeem: "redeem"
    case .refresh(let r): "refresh.\(r.rawValue)"
    case .setPreferences: "setPreferences"
    case .revoked: "revoked"
    case .capabilityChanged: "capabilityChanged"
    case .tokenChanged: "tokenChanged"
    case .turnOff: "turnOff"
    }
  }
}

/// The result of a lane job.
enum PushOperationResult: Sendable, Equatable {
  case redeem(RedeemReport)
  case dropped(PushDropReason)
  /// Any non-redeem operation that completed.
  case completed
}

/// Why a job was dropped.
enum PushDropReason: Sendable, Equatable { case tokenWithdrawn, pushServerChanged, serverRemoved }

/// What one redeem job did.
struct RedeemReport: Sendable, Equatable {
  /// The single redemption attempt.
  let outcome: RedeemOutcome
  /// The first registration's outcome; non-`nil` only when `outcome == .redeemed`.
  let registration: RegistrationOutcome?
  /// Move or re-pair: the old server was released before the redeem.
  let oldReleased: Bool
  /// Move or re-pair: the old server's nickname when its unregister failed (warning already recorded and posted).
  let oldServerMaySend: String?
}

/// Accumulates a `RedeemReport` while the redeem job's events are dispatched.
struct RedeemReportBuilder {
  var outcome: RedeemOutcome = .serverError
  var registration: RegistrationOutcome?
  var oldReleased = false
  var oldServerMaySend: String?
  var report: RedeemReport {
    RedeemReport(outcome: outcome, registration: registration, oldReleased: oldReleased,
                 oldServerMaySend: oldServerMaySend)
  }
}

/// What the `.redeem` effect needs from its job. Passed down the dispatch as a value and never stored.
struct RedeemInput: Sendable {
  let request: PairingRedeemRequest
  let mode: PairingMode
}

// MARK: - PairingLane

extension PushController: PairingLane {
  var pushServer: ServerID? { server?.id }

  /// Returns once `markStarted()` has run; at once afterwards; early if the calling task is cancelled.
  func waitUntilStarted() async {
    guard !isStarted else { return }
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
        if isStarted || Task.isCancelled { cont.resume() } else { startWaiters[id] = cont }
      }
    } onCancel: {
      Task { @MainActor in self.startWaiters.removeValue(forKey: id)?.resume() }
    }
  }

  /// Enqueues `op` and returns its result when the job finishes. FIFO with every other call made on the main actor.
  func enqueue(_ op: PushOperation) async -> PushOperationResult {
    if case .setPreferences(let p) = op { applyPreferences(p); return .completed }
    return await lane.run { [unowned self] in await self.run(op) }
  }

  /// Called by start-up once the pairing is located and the epoch log seeded. Resumes every `waitUntilStarted`.
  func markStarted() {
    isStarted = true
    let waiters = startWaiters
    startWaiters = [:]
    for (_, c) in waiters { c.resume() }
  }
}

extension PushController {
  /// Fire-and-forget enqueue. Preference and token changes apply synchronously and only request a refresh.
  func perform(_ op: PushOperation) {
    switch op {
    case .setPreferences(let p): applyPreferences(p)
    case .tokenChanged: requestRefresh(.tokenChanged, origin: .demand)
    default: lane.enqueue { [weak self] in _ = await self?.run(op) }
    }
  }

  /// Requests one registration, coalesced: at most one in flight plus one follow-up.
  func requestRefresh(_ reason: RefreshReason, origin: RefreshCoalescer.Origin) {
    if case .enqueue = coalescer.request(reason, origin: origin) {
      lane.enqueue { [weak self] in _ = await self?.run(.refresh(reason)) }
    }
  }

  /// The latest APNs token, in memory only.
  func setAPNsToken(_ token: Data?, hex: String?) {
    apnsToken = token
    apnsTokenHex = hex
  }

  func isCurrent(_ ticket: Ticket) -> Bool { machine.generation == ticket.generation }

  /// The job body for every queued operation: the entry check, then the per-case handling.
  func run(_ op: PushOperation) async -> PushOperationResult {
    if case .refresh = op { coalescer.dequeued() }
    if let key = machine.server, removing.contains(key) {
      PushLog.drop(op.logName)
      return .dropped(.serverRemoved)
    }
    var ticket = Ticket(generation: machine.generation)
    switch op {
    case .redeem(let job):
      return await runRedeem(job, ticket: &ticket, op: op.logName)
    case .refresh(let reason):
      if reason == .tokenChanged, let record, apnsTokenHex == record.confirmedApnsTokenHex,
         !record.lastRefreshFailed, record.confirmedPreferences == record.preferences {
        return .completed
      }
      guard await dispatch(.refreshRequested(reason), ticket: &ticket, op: op.logName) else {
        return .dropped(.serverRemoved)
      }
      return .completed
    case .setPreferences(let p):
      applyPreferences(p)
      return .completed
    case .tokenChanged:
      requestRefresh(.tokenChanged, origin: .demand)
      return .completed
    case .revoked(let id):
      let key = PushServerKey(id)
      guard machine.server == key else { return .completed }
      switch machine.phase {
      case .registered, .suspended:
        PushLog.logger.error("push.revoked server=\(id.raw.uuidString, privacy: .public)")
        // The machine accepts a refusal from a registration or from suspension. A refusal seen while idle runs the
        // same sequence, so the event is reduced as if suspended.
        guard await dispatch(.registrationFinished(.revoked), ticket: &ticket, op: op.logName,
                             assumingPhase: .suspended) else { return .dropped(.serverRemoved) }
      default:
        break
      }
      return .completed
    case .capabilityChanged(let id, let hasPush):
      let key = PushServerKey(id)
      guard machine.server == key else { return .completed }
      PushLog.logger.info(
        "push.capability server=\(id.raw.uuidString, privacy: .public) hasPush=\(hasPush, privacy: .public)")
      guard await dispatch(.capabilityChanged(key, hasPush: hasPush), ticket: &ticket, op: op.logName) else {
        return .dropped(.serverRemoved)
      }
      return .completed
    case .turnOff:
      guard await dispatch(.turnOffRequested, ticket: &ticket, op: op.logName) else {
        return .dropped(.serverRemoved)
      }
      return .completed
    }
  }
}

// MARK: - Dispatch

extension PushController {
  /// Reduces `first`, executes its effects in order, and feeds result events back until none remain. Adopts the
  /// generations its own transitions produce. Returns `false` if the operation was dropped as stale.
  ///
  /// `assumingPhase` reduces only the first event as if the machine were in that phase (same server and generation).
  @discardableResult
  func dispatch(_ first: PushEvent, ticket: inout Ticket, op: String,
                assumingPhase: PushState.Phase? = nil, redeem: RedeemInput? = nil) async -> Bool {
    var queue: [PushEvent] = [first]
    var base = assumingPhase.map { PushState(server: machine.server, generation: machine.generation, phase: $0) }
    while !queue.isEmpty {
      let event = queue.removeFirst()
      guard isCurrent(ticket) else { PushLog.drop(op); return false }
      noteForReport(event)
      let (next, effects) = RegistrationMachine.reduce(base ?? machine, event)
      base = nil
      machine = next
      ticket.generation = next.generation
      for effect in effects {
        let result = await execute(effect, phase: next.phase, ticket: ticket, op: op, redeem: redeem)
        guard isCurrent(ticket) else { PushLog.drop(op); return false }
        if let result { queue.append(result) }
      }
      syncServerMirror()
      hooks.changed()
    }
    return true
  }

  /// While a redeem job runs, records `.oldReleased`, `.redeemFinished(o)` and the first `.registrationFinished(o)`.
  private func noteForReport(_ event: PushEvent) {
    guard redeemReport != nil else { return }
    switch event {
    case .oldReleased: redeemReport?.oldReleased = true
    case .redeemFinished(let outcome): redeemReport?.outcome = outcome
    case .registrationFinished(let outcome):
      if redeemReport?.registration == nil { redeemReport?.registration = outcome }
    default: break
    }
  }

  /// Keeps `server` and `record` in step with `machine.server`. Synchronous.
  func syncServerMirror() {
    guard let key = machine.server else {
      server = nil
      record = nil
      return
    }
    let id = ServerID(key)
    server = store.server(id)
    do {
      record = try pairingStore.record(for: id)
    } catch {
      PushLog.storeFault("pairing.read", error)
      record = nil
    }
  }

  /// Reads the latest record for the push server, applies `body`, writes it and mirrors it. On failure: logs
  /// `pairing.write`, sets `storageFault`, returns `false`. On success: clears `storageFault`.
  @discardableResult
  func mutateRecord(_ op: String, _ body: (inout PairingRecord) -> Void) -> Bool {
    guard let key = machine.server else { return false }
    let id = ServerID(key)
    do {
      guard var next = try pairingStore.record(for: id) else {
        PushLog.storeFault("pairing.write", nil)
        storageFault = true
        return false
      }
      body(&next)
      try pairingStore.update(next, for: id)
      record = next
      storageFault = false
      return true
    } catch {
      PushLog.storeFault("pairing.write", error)
      storageFault = true
      return false
    }
  }
}

// MARK: - Effects

extension PushController {
  /// Returns the result event for `unregister`, `redeem` and `register`; otherwise `nil`.
  func execute(_ effect: PushEffect, phase: PushState.Phase, ticket: Ticket, op: String,
               redeem: RedeemInput? = nil) async -> PushEvent? {
    switch effect {
    case .unregister(let key):
      let cause: String = switch phase {
      case .redeeming(.move): "move"
      case .redeeming(.repair): "repair"
      default: "turnOff"
      }
      let ok = await unregister(key, cause: cause, ticket: ticket)
      if case .redeeming = phase { return .oldReleased(unregisterSucceeded: ok) }
      return .unregisterFinished(succeeded: ok)
    case .deleteAttachments(let key):
      let id = ServerID(key)
      if pairingStore.deleteAll(for: id) > 0, pairingStore.deleteAll(for: id) > 0 {
        undeleted.insert(key)
      }
      if server?.id == id {
        server = nil
        record = nil
      }
      return nil
    case .appendEpoch(let key):
      let epoch = PushEpoch(server: key, since: platform.wallClock())
      pushDefaultsStore.update { $0.epochs = PushEpochLog.appending(epoch, to: $0.epochs) }
      return nil
    case .cleanUp:
      await hooks.cleanUp()
      return nil
    case .redeem(let target):
      guard let redeem else {
        assertionFailure("redeem effect outside a redeem job")
        return nil
      }
      return await executeRedeem(target, redeem, ticket: ticket)
    case .register(let reason):
      return await executeRegister(reason, ticket: ticket)
    case .recordWarning(let old):
      recordWarning(old)
      return nil
    case .postRemovedNotice(let key):
      postRemovedNotice(key)
      return nil
    case .publish(let kind):
      syncServerMirror()
      hooks.changed()
      #if DEBUG
      if let ending = Self.endingServer(kind), !undeleted.contains(ending) {
        assert((try? pairingStore.credential(for: ServerID(ending))) == nil, "credential outlived its pairing")
      }
      #endif
      hooks.published(DeviceIdentityChange(kind))
      return nil
    case .setSuspended(let flag):
      mutateRecord("setSuspended") { $0.capabilitySuspended = flag }
      if let key = machine.server {
        PushLog.logger.info(
          "push.capability server=\(key.raw.uuidString, privacy: .public) hasPush=\(!flag, privacy: .public)")
      }
      return nil
    }
  }

  /// The server whose push ends with `kind`, if any.
  static func endingServer(_ kind: IdentityChangeKind) -> PushServerKey? {
    switch kind {
    case .enabled: nil
    case .moved(let from, _): from
    case .revoked(let k), .turnedOff(let k), .serverRemoved(let k): k
    }
  }

  /// Best-effort DELETE. `true` when the server no longer holds the device (a refusal means already gone).
  func unregister(_ key: PushServerKey, cause: String, ticket: Ticket) async -> Bool {
    let id = ServerID(key)
    let credential: DeviceCredential?
    do {
      credential = try pairingStore.credential(for: id)
    } catch {
      PushLog.storeFault("credential.read", error)
      logUnregister(id, cause: cause, outcome: "storage")
      return false
    }
    guard let credential else {
      logUnregister(id, cause: cause, outcome: "noCredential")
      return true
    }
    guard let saved = store.server(id) else {
      logUnregister(id, cause: cause, outcome: "notSaved")
      return false
    }
    do {
      try await store.makeClient(for: saved.baseURL).deleteDevice(credential: credential)
      logUnregister(id, cause: cause, outcome: "ok")
      return true
    } catch {
      let outcome = RefusalMapping.registrationOutcome(error)
      logUnregister(id, cause: cause, outcome: outcome.logName)
      return RefusalMapping.unregisterSucceeded(outcome)
    }
  }

  /// `push.unregister.outcome server cause outcome`: info when ok, error otherwise.
  func logUnregister(_ server: ServerID, cause: String, outcome: String) {
    if outcome == "ok" || outcome == "noCredential" {
      PushLog.logger.info("""
        push.unregister.outcome server=\(server.raw.uuidString, privacy: .public) \
        cause=\(cause, privacy: .public) outcome=\(outcome, privacy: .public)
        """)
    } else {
      PushLog.logger.error("""
        push.unregister.outcome server=\(server.raw.uuidString, privacy: .public) \
        cause=\(cause, privacy: .public) outcome=\(outcome, privacy: .public)
        """)
    }
  }
}

// MARK: - Registration

extension PushController {
  /// One PUT with the latest values. Always ends with `coalescer.finished()`, enqueueing the follow-up if any.
  func executeRegister(_ reason: RefreshReason, ticket: Ticket) async -> PushEvent? {
    coalescer.began()
    let event = await registerOnce(reason, ticket: ticket)
    if let followUp = coalescer.finished() {
      lane.enqueue { [weak self] in _ = await self?.run(.refresh(followUp)) }
    }
    return event
  }

  private func registerOnce(_ reason: RefreshReason, ticket: Ticket) async -> PushEvent? {
    guard let key = machine.server, let saved = store.server(ServerID(key)) else {
      assertionFailure("register without a saved push server")
      return nil
    }
    let id = saved.id
    let now = { [platform] in platform.wallClock() }

    // Credential and the latest record, read fresh at send time.
    let credential: DeviceCredential?
    let current: PairingRecord?
    do {
      credential = try pairingStore.credential(for: id)
      current = try pairingStore.record(for: id)
    } catch {
      PushLog.storeFault("credential.read", error)
      return fail(.storage, id: id, reason: reason, at: now())
    }
    guard let credential, let current else {
      PushLog.storeFault("credential.read", nil)
      return fail(.storage, id: id, reason: reason, at: now())
    }

    // Token.
    if apnsToken == nil {
      platform.registrar.register()
      let waited = await tokenWaiter.wait(Timing.apnsTokenWait)
      guard isCurrent(ticket) else { return nil }
      if apnsToken == nil, let waited { setAPNsToken(waited, hex: Self.hex(waited)) }
    }
    guard let token = apnsToken,
          let request = try? DeviceRegistrationRequest(apnsToken: token, environment: platform.environment,
                                                       preferences: current.preferences) else {
      return fail(.apnsUnavailable, id: id, reason: reason, at: now())
    }
    let sentHex = request.apnsToken
    mutateRecord("register.attempt") { r in
      r.lastRefreshAttemptAt = now()
      if reason == .environmentUnknown { r.needsRefresh = false }
    }

    // Send, only to the push server's own address.
    let result: Result<DeviceRegistrationResponse, PulseError>
    do {
      result = .success(try await store.makeClient(for: saved.baseURL).putDevice(request, credential: credential))
    } catch {
      result = .failure(error)
    }
    guard isCurrent(ticket) else { return nil }

    switch result {
    case .failure(.cancelled):
      return cancelled(id: id, reason: reason, hex: sentHex)
    case .success where Task.isCancelled:
      return cancelled(id: id, reason: reason, hex: sentHex)
    case .success(let response):
      let at = now()
      mutateRecord("register.ok") { r in
        r.confirmedPreferences = response.preferences
        r.confirmedApnsTokenHex = sentHex
        switch response.environment {
        case .known(let env):
          r.environment = env
          r.needsRefresh = false
        case .unknown:
          r.needsRefresh = true
        }
        r.registeredAt = r.registeredAt ?? at
        r.lastRefreshAt = at
        r.lastError = nil
        r.lastRefreshFailed = false
      }
      background.submitNext(lastRefreshAt: at)
      logOutcome(id, reason: reason, outcome: RegistrationOutcome.ok.logName, hex: sentHex)
      return .registrationFinished(.ok)
    case .failure(let error):
      let outcome = RefusalMapping.registrationOutcome(error)
      switch outcome {
      case .revoked:
        PushLog.logger.error("push.revoked server=\(id.raw.uuidString, privacy: .public)")
      case .transient(let code):
        let at = now()
        mutateRecord("register.failed") { r in
          r.lastError = RegistrationErrorSummary(code: code, at: at)
          r.lastRefreshFailed = true
        }
      case .ok, .capabilityLost:
        break
      }
      logOutcome(id, reason: reason, outcome: outcome.logName, hex: sentHex)
      return .registrationFinished(outcome)
    }
  }

  /// Records a local failure (no request was sent) and reports it as transient.
  private func fail(_ code: RegistrationErrorCode, id: ServerID, reason: RefreshReason, at: Date) -> PushEvent {
    mutateRecord("register.failed") { r in
      r.lastError = RegistrationErrorSummary(code: code, at: at)
      r.lastRefreshFailed = true
    }
    let outcome = RegistrationOutcome.transient(code)
    logOutcome(id, reason: reason, outcome: outcome.logName, hex: apnsTokenHex)
    return .registrationFinished(outcome)
  }

  /// Background expiration: nothing is recorded, and the machine leaves `.registering`.
  private func cancelled(id: ServerID, reason: RefreshReason, hex: String) -> PushEvent {
    logOutcome(id, reason: reason, outcome: "cancelled", hex: hex)
    return .registrationFinished(.transient(.timeout))
  }

  /// `push.register.outcome server reason outcome tokenSuffix`: info for `ok`, error otherwise.
  private func logOutcome(_ id: ServerID, reason: RefreshReason, outcome: String, hex: String?) {
    let suffix = PushLog.tokenSuffix(hex)
    if outcome == "ok" {
      PushLog.logger.info("""
        push.register.outcome server=\(id.raw.uuidString, privacy: .public) \
        reason=\(reason.rawValue, privacy: .public) outcome=\(outcome, privacy: .public) \
        tokenSuffix=\(suffix, privacy: .public)
        """)
    } else {
      PushLog.logger.error("""
        push.register.outcome server=\(id.raw.uuidString, privacy: .public) \
        reason=\(reason.rawValue, privacy: .public) outcome=\(outcome, privacy: .public) \
        tokenSuffix=\(suffix, privacy: .public)
        """)
    }
  }

  /// Lowercase hex of `data`.
  static func hex(_ data: Data) -> String { data.map { String(format: "%02x", $0) }.joined() }
}

// MARK: - Preferences, warnings and the removed notice

extension PushController {
  /// Synchronous: saved locally at once, then one refresh requested.
  func applyPreferences(_ p: NotificationPreferences) {
    let ok = mutateRecord("setPreferences") { $0.preferences = p }
    hooks.changed()
    if ok { requestRefresh(.preferencesChanged, origin: .demand) }
  }

  /// `.recordWarning(old)`: persisted, then posted at once.
  func recordWarning(_ old: PushServerKey) {
    let nickname = store.server(ServerID(old))?.nickname ?? removalNickname[old] ?? ""
    let warning = PushWarning(id: UUID(), kind: .oldServerMaySend(nickname: nickname), at: platform.wallClock())
    pushDefaultsStore.update { $0.pendingWarnings.append(warning) }
    redeemReport?.oldServerMaySend = nickname
    notices.post(NotificationNotices.oldServerMaySend(warning))
  }

  /// `.postRemovedNotice(key)`: persisted; posted now if foreground, else at the next activation.
  func postRemovedNotice(_ key: PushServerKey) {
    let nickname = store.server(ServerID(key))?.nickname ?? removalNickname[key] ?? ""
    let notice = RemovedNotice(nickname: nickname, at: platform.wallClock())
    pushDefaultsStore.update { $0.pendingRemovedNotice = notice }
    if hooks.isForeground() { hooks.postRemovedNotice() }
  }
}

// MARK: - Redeem

extension PushController {
  /// The redeem job: server and mode checks, then the token is taken, then the whole sequence is dispatched.
  /// The token `String` lives only in locals and the request value; the report and request are cleared on every path.
  private func runRedeem(_ job: PairingRedeemJob, ticket: inout Ticket, op: String) async -> PushOperationResult {
    guard store.server(job.server) != nil, !store.pendingRemovals.contains(job.server) else {
      return .dropped(.serverRemoved)
    }
    let current = pushServer
    let modeMatches = switch job.mode {
    case .fresh: current == nil
    case .repair: current == job.server
    case .move(let from): current == ServerID(from)
    }
    guard modeMatches else { return .dropped(.pushServerChanged) }
    guard let token = job.token.take() else { return .dropped(.tokenWithdrawn) }

    let request: PairingRedeemRequest
    do {
      request = try PairingRedeemRequest(validatingToken: token, displayName: job.displayName)
    } catch {
      assertionFailure("the pairing flow validated the token and display name")
      return .redeem(RedeemReportBuilder().report)
    }

    hooks.permissionObserved(job.permission)
    switch job.permission.authorization {
    case .authorized, .provisional, .ephemeral: platform.registrar.register()
    case .notDetermined, .denied: break
    }

    redeemReport = RedeemReportBuilder()
    defer { redeemReport = nil }
    let input = RedeemInput(request: request, mode: job.mode)
    guard await dispatch(.redeemRequested(server: PushServerKey(job.server), mode: job.mode), ticket: &ticket,
                         op: op, redeem: input) else {
      return .dropped(.serverRemoved)
    }
    return .redeem((redeemReport ?? RedeemReportBuilder()).report)
  }

  /// The `.redeem(target)` effect: one attempt, then the new pairing is stored before the machine moves on.
  func executeRedeem(_ target: PushServerKey, _ input: RedeemInput, ticket: Ticket) async -> PushEvent? {
    let id = ServerID(target)
    let mode = Self.modeLogName(input.mode)
    guard let saved = store.server(id) else {
      logPairOutcome(id, mode: mode, outcome: .serverError)
      return .redeemFinished(.serverError)
    }

    let redemption: PairingRedemption
    do {
      redemption = try await store.makeClient(for: saved.baseURL).redeemPairing(input.request)
    } catch {
      let outcome = RefusalMapping.redeemOutcome(error)
      logPairOutcome(id, mode: mode, outcome: outcome)
      return .redeemFinished(outcome)
    }

    // Fenced by a removal while the request was out: give the new credential back, store nothing.
    guard isCurrent(ticket) else {
      await deleteNewDevice(redemption.credential, baseURL: saved.baseURL, id: id)
      return nil
    }
    guard store.server(id) != nil, !store.pendingRemovals.contains(id) else {
      await deleteNewDevice(redemption.credential, baseURL: saved.baseURL, id: id)
      logPairOutcome(id, mode: mode, outcome: .serverError)
      return .redeemFinished(.serverError)
    }

    let record = PairingRecord.fresh(deviceID: redemption.deviceID, displayName: input.request.displayName,
                                     environment: platform.environment)
    do {
      try pairingStore.saveNewPairing(credential: redemption.credential, record: record, for: id)
    } catch {
      PushLog.storeFault("pairing.write", error)
      await deleteNewDevice(redemption.credential, baseURL: saved.baseURL, id: id)
      logPairOutcome(id, mode: mode, outcome: .storageFailed)
      return .redeemFinished(.storageFailed)
    }

    syncServerMirror()
    pushDefaultsStore.update { $0.pendingRemovedNotice = nil }
    notices.dismiss(id: Self.removedNoticeID)
    logPairOutcome(id, mode: mode, outcome: .redeemed)
    return .redeemFinished(.redeemed)
  }

  /// Best-effort DELETE with a credential that was never stored. Logged, never surfaced.
  private func deleteNewDevice(_ credential: DeviceCredential, baseURL: URL, id: ServerID) async {
    do {
      try await store.makeClient(for: baseURL).deleteDevice(credential: credential)
      logUnregister(id, cause: "repair", outcome: "ok")
    } catch {
      logUnregister(id, cause: "repair", outcome: RefusalMapping.registrationOutcome(error).logName)
    }
  }

  /// `push.pair.outcome server mode outcome`: info for `redeemed`, error otherwise.
  private func logPairOutcome(_ id: ServerID, mode: String, outcome: RedeemOutcome) {
    let name = outcome.logName
    if outcome == .redeemed {
      PushLog.logger.info("""
        push.pair.outcome server=\(id.raw.uuidString, privacy: .public) mode=\(mode, privacy: .public) \
        outcome=\(name, privacy: .public)
        """)
    } else {
      PushLog.logger.error("""
        push.pair.outcome server=\(id.raw.uuidString, privacy: .public) mode=\(mode, privacy: .public) \
        outcome=\(name, privacy: .public)
        """)
    }
  }

  static func modeLogName(_ mode: PairingMode) -> String {
    switch mode {
    case .fresh: "fresh"
    case .repair: "repair"
    case .move: "move"
    }
  }
}

// MARK: - Turn off, removal and repair

extension PushController {
  /// The turn-off job body: `.turnOffRequested`, then the DELETE and the local release. Run inside a lane job.
  func runTurnOff() async -> PushOperationResult { await run(.turnOff) }

  /// Set by the coordinator around the turn-off job, so the view shows progress until it ends.
  func markTurnOffPending(_ pending: Bool) { turnOffPending = pending }

  /// The removal participant's work. Not a lane job: it fences the generation so any running job stops without
  /// writing, makes one bounded DELETE, then releases the server locally. It makes no store mutation.
  func prepareRemoval(of server: ServerID) async {
    let key = PushServerKey(server)
    guard machine.server == key else { return }
    removing.insert(key)
    machine.generation &+= 1
    defer { removing.remove(key) }
    let saved = store.server(server)
    removalNickname[key] = saved?.nickname
    var succeeded = false
    do {
      if let credential = try pairingStore.credential(for: server) {
        if let saved {
          let client = store.makeClient(for: saved.baseURL)
          let result = await Deadline.run(Timing.removalCleanup - .seconds(1), clock: platform.clock) {
            do throws(PulseError) {
              try await client.deleteDevice(credential: credential)
              return RegistrationOutcome.ok
            } catch {
              return RefusalMapping.registrationOutcome(error)
            }
          }
          succeeded = result.map(RefusalMapping.unregisterSucceeded) ?? false
          logUnregister(server, cause: "removal", outcome: result?.logName ?? "timeout")
        }
      } else {
        succeeded = true
      }
    } catch {
      PushLog.storeFault("credential.read", error)
      logUnregister(server, cause: "removal", outcome: "storage")
    }
    var ticket = Ticket(generation: machine.generation)
    await dispatch(.removalPrepared(key, unregisterSucceeded: succeeded), ticket: &ticket, op: "prepareRemoval")
  }

  /// The push server vanished from the list without removal participants running: ends push locally, no network.
  func finishVanished(_ key: PushServerKey) async {
    guard machine.server == key else { return }
    var ticket = Ticket(generation: machine.generation)
    await dispatch(.removalPrepared(key, unregisterSucceeded: true), ticket: &ticket, op: "finishVanished")
  }

  /// Retries deleting the attachments of every server whose earlier delete failed; successes are forgotten.
  func retryUndeleted() {
    for key in undeleted where pairingStore.deleteAll(for: ServerID(key)) == 0 {
      undeleted.remove(key)
    }
  }
}
