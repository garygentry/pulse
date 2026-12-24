import Foundation
import Observation
import OSLog
import PulseKit

// MARK: - ConnectionStore

/// The observable connection store: the saved-server list, the active server, its live connection state, and the
/// per-server extension points for later features.
///
/// Concurrency: `@MainActor`. Persistence runs on `ServerRegistry` (actor + FIFO lane); network I/O runs on
/// `PulseClient`/`EventStream` (actors); connection logic is the pure `ConnectionMachine`. Observation: every
/// `public` stored property below is observable; screens read them in SwiftUI views.
@MainActor @Observable
public final class ConnectionStore {

  // MARK: Observable state

  /// Every saved server, in display order. Each carries its last `HandshakeRecord`.
  public private(set) var servers: [SavedServer] = []

  /// The active server, or `nil` when `servers` is empty.
  public private(set) var active: SavedServer?

  /// The active server's connection state; `nil` when there is no active server. In Debug builds a state override,
  /// if set, replaces it.
  public var state: ConnectionState? {
    #if DEBUG
    if let forced = debugStateOverride, active != nil { return forced }
    #endif
    return machineState
  }

  /// When `state` last changed kind (wall clock), for Diagnostics' time-in-state; `nil` with no server.
  public private(set) var stateSince: Date?

  /// When the last live-event `tick` (not a heartbeat) arrived for the active server (wall clock). Reset to `nil` on
  /// activation. In memory only, never persisted.
  public private(set) var lastEventAt: Date?

  /// The last connection error for the active server (`.incompatible` after an incompatible handshake). Kept after
  /// recovery so Diagnostics can show it; cleared on switching servers. Never `.cancelled`.
  public private(set) var lastError: PulseError?

  /// The last failed store operation (rename, switch, remove, record); cleared by the next successful mutation.
  public private(set) var lastStoreError: StoreError?

  /// `true` once the saved list has been read at launch (successfully, as corrupt, or as unavailable).
  public private(set) var isLoaded: Bool = false

  /// Servers whose removal is in progress (participants may take up to `Timing.removalCleanup`).
  public private(set) var pendingRemovals: Set<ServerID> = []

  /// The active server's client; `nil` with no active server. Replaced on every switch.
  public var client: PulseClient? { connection?.client }

  /// Namespaced per-server secure storage for later features.
  public let attachments: ServerAttachmentStore

  /// The last read failure per source for the active server. Screens record into it; Diagnostics reads it.
  /// One instance for the store's life.
  public let readFailures = ReadFailureLog()

  /// The transport policy every `PulseClient` (and so every `EventStream`) the store creates uses.
  public nonisolated let transport: TransportPolicy

  /// The stored copy of `machine?.state`, refreshed after each dispatch.
  private var machineState: ConnectionState?

  #if DEBUG
  /// The forced state, if any. Compiled only in Debug.
  private var debugStateOverride: ConnectionState?
  #endif

  // MARK: Dependencies

  @ObservationIgnored private let dependencies: Dependencies
  @ObservationIgnored private let registry: ServerRegistry
  @ObservationIgnored let time: MachineTimeSource
  @ObservationIgnored private let connectionLog = Logger.pulse(.connection)
  @ObservationIgnored private let handshakeLog = Logger.pulse(.handshake)
  @ObservationIgnored private let storeLog = Logger.pulse(.store)
  @ObservationIgnored private let signposter = OSSignposter(logger: Logger.pulse(.connection))

  // MARK: Executor state (main-actor confined)

  @ObservationIgnored private(set) var machine: ConnectionMachine?
  @ObservationIgnored private(set) var connection: (any ServerConnection)?
  /// The server `connection` and `machine` belong to.
  @ObservationIgnored private(set) var connectedID: ServerID?
  @ObservationIgnored private(set) var generation: Generation = .initial
  /// `true` while `deactivateCurrent()` awaits the old stream's close.
  @ObservationIgnored private var isDeactivating = false
  @ObservationIgnored private(set) var inFlight: [UUID: Task<Void, Never>] = [:]
  @ObservationIgnored private(set) var handshakeTask: Task<Void, Never>?
  @ObservationIgnored private(set) var timers: [TimerID: (token: UInt64, task: Task<Void, Never>)] = [:]
  @ObservationIgnored private var timerSeq: UInt64 = 0
  @ObservationIgnored private var streamTask: Task<Void, Never>?
  @ObservationIgnored private(set) var streamHeld = false
  @ObservationIgnored private var streamOps: Task<Void, Never>?
  @ObservationIgnored private var identitySubscribers: [ViewKind: [UUID: AsyncStream<Void>.Continuation]] = [:]
  @ObservationIgnored private var handshakeOverlay: [ServerID: HandshakeRecord] = [:]
  /// Registered removal participants (readable by tests through `@testable`).
  @ObservationIgnored private(set) var participants: [any ServerRemovalParticipant] = []
  /// The installed handshake credential provider (readable by tests through `@testable`).
  @ObservationIgnored private(set) var credentialProvider: (any HandshakeCredentialProvider)?

  // MARK: Lifecycle state

  @ObservationIgnored private(set) var presence: ScenePresence = .launching
  @ObservationIgnored private var started = false
  @ObservationIgnored private var loadUnavailable = false
  @ObservationIgnored private var appliedRevision: UInt64?
  /// The active id of the newest applied snapshot; activation targets it.
  @ObservationIgnored private var desiredActiveID: ServerID?
  @ObservationIgnored private var activationTask: Task<Void, Never>?
  @ObservationIgnored private var pendingActivationEvent = false
  @ObservationIgnored private var hasActivatedOnce = false
  @ObservationIgnored private var lastKind: String?
  @ObservationIgnored private var lastPath: NetworkPathSnapshot?
  @ObservationIgnored private var handshakeStartedAt: ContinuousClock.Instant?
  @ObservationIgnored private var lastHandshakeDuration: Duration?
  @ObservationIgnored private var lastHandshakeRaw: Result<SessionPayload, PulseError>?
  @ObservationIgnored private var startedAt: ContinuousClock.Instant?
  @ObservationIgnored private var coldLaunch: OSSignpostIntervalState?

  // MARK: Construction and launch

  /// The production store: Keychain storage (service `"<bundleID>.servers"`), `ContinuousClock`, `NWPathMonitor`.
  /// - Parameter transport: `.httpsOnly`, or a Debug-only `.debug(allowance)` from DebugSupport.
  public convenience init(transport: TransportPolicy = .httpsOnly) {
    self.init(dependencies: Dependencies(
      secureStore: KeychainSecureStore(),
      clock: ContinuousClock(),
      wallClock: { Date() },
      makeConnection: { PulseServerConnection(server: $0, transport: transport) },
      transport: transport,
      makeReconnectPolicy: { ReconnectPolicy() },
      makeRandomSource: { SystemRandomSource() },
      pathObserver: NWPathObserver()))
  }

  /// Designated initialiser (tests inject every dependency).
  init(dependencies: Dependencies) {
    self.dependencies = dependencies
    self.time = MachineTimeSource(clock: dependencies.clock)
    self.transport = dependencies.transport
    let attachments = ServerAttachmentStore(secureStore: dependencies.secureStore)
    self.attachments = attachments
    self.registry = ServerRegistry(secureStore: dependencies.secureStore, attachments: attachments)
  }

  /// Reads the saved list, sweeps orphaned attachments, publishes it, sets `isLoaded`, and activates the active server
  /// (handshake first). Call once, as early as possible at launch; later calls return at once.
  public func start() async {
    guard !started else { return }
    started = true
    startedAt = time.now()
    coldLaunch = signposter.beginInterval("coldLaunch")

    let result = await registry.load()
    switch result {
    case .loaded: break
    case .corrupt: storeLog.notice("store.load result=corrupt")
    case .unavailable(let error, _):
      loadUnavailable = true
      lastStoreError = error
    }
    await apply(result.snapshot, activating: false)
    isLoaded = true
    if desiredActiveID != nil {
      await activate(desiredActiveID)
    } else {
      endColdLaunch()
    }
    startPathObserver()
  }

  /// A new `PulseClient` for `baseURL` under the store's `transport`. The client is not retained by the store.
  public func makeClient(for baseURL: URL) -> PulseClient {
    PulseClient(baseURL: baseURL, transport: transport)
  }

  // MARK: Queries

  /// The saved server with this id, or `nil`.
  public func server(_ id: ServerID) -> SavedServer? {
    servers.first { $0.id == id }
  }

  /// The saved server whose normalised address equals `baseURL` (`absoluteString`), or `nil`.
  public func server(withBaseURL baseURL: URL) -> SavedServer? {
    servers.first { $0.baseURL.absoluteString == baseURL.absoluteString }
  }

  /// The server's capability names from its latest handshake (the active server's in-memory result, or the persisted
  /// record), or `[]` if never handshaken. Unknown names are kept.
  public func capabilities(of id: ServerID) -> [ServerCapability] {
    if id == connectedID, let caps = machine?.capabilities { return caps }
    return server(id)?.lastHandshake?.capabilities ?? []
  }

  /// A fresh stream per call that yields once each time the active server's identity for `view` changes, including
  /// the first identity after activation, and once for every view after a successful operator retry. Never yields
  /// for a non-active server. Finishes when the consuming task is cancelled, which unregisters it.
  public func identityChanged(_ view: ViewKind) -> AsyncStream<Void> {
    let (stream, continuation) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
    let key = UUID()
    identitySubscribers[view, default: [:]][key] = continuation
    continuation.onTermination = { [weak self] _ in
      Task { @MainActor in self?.identitySubscribers[view]?[key] = nil }
    }
    return stream
  }

  // MARK: Mutations

  /// Saves a server, or reports that its address is already saved.
  /// - Throws: `StoreError.keychain(_)` if the list could not be written (or the Keychain was unreadable at launch).
  @discardableResult
  public func add(baseURL: URL, nickname: String? = nil, handshake: HandshakeRecord?, activate: Bool = true)
    async throws(StoreError) -> AddServerOutcome {
    let (outcome, snapshot) = try await registry.add(
      baseURL: baseURL, nickname: nickname, handshake: handshake, activate: activate)
    lastStoreError = nil
    await apply(snapshot)
    return outcome
  }

  /// Persists a handshake result for a server. Failures set `lastStoreError`; never thrown.
  public func recordHandshake(_ record: HandshakeRecord, for id: ServerID) async {
    do {
      let snapshot = try await registry.recordHandshake(record, for: id)
      await apply(snapshot)
    } catch .unknownServer {
      // Removed meanwhile; the registry logged it.
    } catch {
      lastStoreError = error
    }
  }

  /// Makes `id` active: cancels the old server's work, awaits its stream close, then activates `id` (handshake
  /// first). A no-op if already active. Failures set `lastStoreError`.
  public func switchTo(_ id: ServerID) async {
    guard id != desiredActiveID else { return }
    do {
      let snapshot = try await registry.switchTo(id)
      lastStoreError = nil
      await apply(snapshot)
    } catch {
      lastStoreError = error
    }
  }

  /// Renames a server; empty reverts to the host. Failures set `lastStoreError`.
  public func rename(_ id: ServerID, to nickname: String) async {
    do {
      let snapshot = try await registry.rename(id, to: nickname)
      lastStoreError = nil
      await apply(snapshot)
    } catch {
      lastStoreError = error
    }
  }

  /// Removes a server after the caller has confirmed with the operator: participants (bounded), then attachments,
  /// then the list entry; activates the most recent remaining server or empties the store.
  public func remove(_ id: ServerID) async {
    let wasActive = id == connectedID
    if wasActive {
      await chainActivation { await self.deactivateCurrent() }
    }
    pendingRemovals.insert(id)
    defer { pendingRemovals.remove(id) }
    do {
      let result = try await registry.remove(id, participants: participants, clock: dependencies.clock)
      pendingRemovals.remove(id)
      lastStoreError = nil
      handshakeOverlay[id] = nil
      await apply(result.snapshot)
    } catch {
      pendingRemovals.remove(id)
      lastStoreError = error
      if wasActive, desiredActiveID == id {
        await activate(id)
      }
    }
  }

  // MARK: Connection control

  /// Operator retry: reruns the handshake and current reads now; the stream reopen still respects the floor.
  /// A no-op with no active server or in the background.
  public func retry() {
    guard machine != nil, presence != .background else { return }
    dispatch(.operatorRetry)
  }

  /// Reports a failed current-view read made by a screen. Ignored unless `server` is the active server;
  /// `.cancelled` is ignored.
  public func reportReadFailure(_ error: PulseError, view: ViewKind, server: ServerID) {
    guard server == connectedID, machine != nil, error != .cancelled else { return }
    dispatch(.readCompleted(generation, view, .failed(error)))
  }

  /// Installs (or clears) the provider of the device credential sent on the active server's handshake. Call at
  /// composition, before `start()`. Held strongly; the provider must not retain the store.
  public func setHandshakeCredentialProvider(_ provider: (any HandshakeCredentialProvider)?) {
    credentialProvider = provider
  }

  /// Registers a removal participant. Register at app start; participants are never unregistered.
  public func register(removalParticipant: any ServerRemovalParticipant) {
    participants.append(removalParticipant)
  }

  // MARK: Scene lifecycle

  /// The scene became active. After a background period: new generation, handshake, fresh stream; also retries a
  /// launch-time Keychain read that failed. The first call after launch is a no-op.
  public func sceneDidBecomeActive() {
    switch presence {
    case .launching:
      presence = .foreground
    case .foreground:
      return
    case .background:
      presence = .foreground
      connectionLog.info("connection.scene-phase phase=\("active", privacy: .public)")
      if started { startPathObserver() }
      if loadUnavailable {
        Task { await self.reloadAfterUnavailable() }
      }
      if isDeactivating {
        // The connection is being taken down for a switch or removal. Its machine must not start new work, which the
        // take-down would no longer cancel and the next server would then mistake for its own. The next server is
        // activated in the foreground once the take-down has finished.
      } else if pendingActivationEvent, machine != nil {
        pendingActivationEvent = false
        dispatch(.activate(generation))
      } else if machine != nil {
        generation = generation.next()
        dispatch(.foreground(generation))
      }
    }
  }

  /// The scene entered the background: close the stream, cancel timers and in-flight work, stop the path monitor.
  public func sceneDidEnterBackground() {
    guard presence != .background else { return }
    presence = .background
    connectionLog.info("connection.scene-phase phase=\("background", privacy: .public)")
    if machine != nil, !pendingActivationEvent { dispatch(.background) }
    cancelWork()
    dependencies.pathObserver?.stop()
    lastPath = nil
  }

  #if DEBUG
  /// Forces `state` for screenshots of states the mock cannot produce. `nil` clears it. Ignored with no active
  /// server. Debug only.
  public func setDebugStateOverride(_ state: ConnectionState?) {
    guard active != nil || state == nil else { return }
    debugStateOverride = state
  }

  /// Wipes every item this store's Keychain service holds. Removal participants are not run. Debug only.
  /// - Throws: `StoreError.keychain(_)` on the first delete that fails.
  public func debugResetAll() async throws(StoreError) {
    let snapshot = try await registry.debugResetAll()
    loadUnavailable = false
    handshakeOverlay = [:]
    if started { await apply(snapshot) }
  }

  /// A store backed by `InMemorySecureStore`, for tests in other modules and previews. Debug only.
  /// The seeds are encoded into the in-memory `servers.v1` before construction; call `start()` to load them.
  public static func inMemory(
    servers: [(baseURL: URL, nickname: String?)] = [],
    clock: any Clock<Duration> = ContinuousClock(),
    transport: TransportPolicy = .httpsOnly
  ) -> ConnectionStore {
    ConnectionStore(dependencies: .inMemory(
      store: InMemorySecureStore.seeded(servers: servers), clock: clock, transport: transport))
  }
  #endif
}

// MARK: - Dependencies and time

extension ConnectionStore {
  /// Everything the store needs, injectable for tests.
  struct Dependencies: Sendable {
    /// Keychain in production; `InMemorySecureStore` in tests.
    var secureStore: any SecureStore
    /// Drives timers and the removal deadline.
    var clock: any Clock<Duration>
    /// Wall clock for `ConnectionState` dates and `stateSince`.
    var wallClock: @Sendable () -> Date
    /// Builds the connection adapter for a server.
    var makeConnection: @Sendable (SavedServer) -> any ServerConnection
    /// The transport policy every `PulseClient` the store creates uses.
    var transport: TransportPolicy
    /// Builds the store-owned failure-retry policy for each new machine.
    var makeReconnectPolicy: @Sendable () -> ReconnectPolicy
    /// Builds the jitter source for each new machine.
    var makeRandomSource: @Sendable () -> any RandomSource
    /// Network path observer; `nil` disables it.
    var pathObserver: (any NetworkPathObserving)?

    #if DEBUG
    /// In-memory storage, the given clock, production connections, no path observer.
    static func inMemory(store: InMemorySecureStore, clock: any Clock<Duration>, transport: TransportPolicy)
      -> Dependencies {
      Dependencies(
        secureStore: store,
        clock: clock,
        wallClock: { Date() },
        makeConnection: { PulseServerConnection(server: $0, transport: transport) },
        transport: transport,
        makeReconnectPolicy: { ReconnectPolicy() },
        makeRandomSource: { SystemRandomSource() },
        pathObserver: nil)
    }
    #endif
  }
}

#if DEBUG
extension InMemorySecureStore {
  /// A store whose `servers.v1` holds `servers`; the first becomes active.
  static func seeded(servers: [(baseURL: URL, nickname: String?)]) -> InMemorySecureStore {
    guard !servers.isEmpty else { return InMemorySecureStore() }
    let saved = servers.map { seed in
      SavedServer(id: .make(), baseURL: seed.baseURL,
                  nickname: ServerRegistry.defaultNickname(seed.baseURL, seed.nickname), lastHandshake: nil)
    }
    let record = ServerListRecord(
      formatVersion: ServerListRecord.currentFormatVersion, servers: saved,
      activeID: saved.first?.id, recency: saved.map(\.id))
    guard let bytes = try? record.encoded() else { return InMemorySecureStore() }
    return InMemorySecureStore(items: [ServerListRecord.account: bytes])
  }
}
#endif

/// Converts the injected clock into the `ContinuousClock.Instant`s the machine expects: a fixed base plus the
/// injected clock's elapsed time. Under a `TestClock`, time moves only when the test advances it.
struct MachineTimeSource: Sendable {
  let base: ContinuousClock.Instant
  private let elapsed: @Sendable () -> Duration

  init<C: Clock>(clock: C) where C.Duration == Duration {
    let start = clock.now
    self.base = .now
    self.elapsed = { start.duration(to: clock.now) }
  }

  func now() -> ContinuousClock.Instant { base.advanced(by: elapsed()) }
}

/// The store's view of the scene, driven by `sceneDidBecomeActive`/`sceneDidEnterBackground`.
enum ScenePresence: Sendable, Equatable { case launching, foreground, background }

// MARK: - Snapshot application and activation

extension ConnectionStore {
  /// Applies a snapshot if newer than the last applied; activates or deactivates when `activeID` changed.
  func apply(_ snapshot: RegistrySnapshot) async {
    await apply(snapshot, activating: true)
  }

  private func apply(_ snapshot: RegistrySnapshot, activating: Bool) async {
    if let appliedRevision, snapshot.revision <= appliedRevision { return }
    appliedRevision = snapshot.revision
    servers = snapshot.servers.map { server in
      var server = server
      if let overlay = handshakeOverlay[server.id] { server.lastHandshake = overlay }
      return server
    }
    active = servers.first { $0.id == snapshot.activeID }
    readFailures.noteActiveServer(active?.id)
    let changed = desiredActiveID != snapshot.activeID
    desiredActiveID = snapshot.activeID
    #if DEBUG
    if active == nil { debugStateOverride = nil }
    #endif
    if activating, changed { await activate(snapshot.activeID) }
  }

  /// Serialised activation: awaits the previous activation, deactivates the current server, then activates `id`.
  func activate(_ id: ServerID?) async {
    await chainActivation { await self.performActivation(id) }
  }

  /// Runs `body` after every earlier activation step finished.
  private func chainActivation(_ body: @escaping @MainActor () async -> Void) async {
    let previous = activationTask
    let task = Task { @MainActor in
      await previous?.value
      await body()
    }
    activationTask = task
    await task.value
  }

  private func performActivation(_ id: ServerID?) async {
    // A later snapshot may have superseded this request.
    guard id == desiredActiveID else { return }
    if let id, id == connectedID, machine != nil { return }
    await deactivateCurrent()

    guard let id, let server = server(id) else {
      machineState = nil
      stateSince = nil
      lastKind = nil
      return
    }
    connection = dependencies.makeConnection(server)
    connectedID = id
    machine = ConnectionMachine(
      generation: generation,
      policy: dependencies.makeReconnectPolicy(),
      random: dependencies.makeRandomSource(),
      anchor: .init(instant: time.now(), date: dependencies.wallClock()))
    stateSince = dependencies.wallClock()
    lastKind = machine?.stateKind
    machineState = machine?.state
    if presence == .background {
      pendingActivationEvent = true
      return
    }
    dispatch(.activate(generation))
  }

  /// Cancels the current server's work: bump generation, cancel in-flight tasks and all timers, await stream close,
  /// drop the machine and connection.
  func deactivateCurrent() async {
    isDeactivating = true
    defer { isDeactivating = false }
    generation = generation.next()
    cancelWork()
    for (_, timer) in timers { timer.task.cancel() }
    timers = [:]
    streamTask?.cancel()
    streamTask = nil
    let pendingOps = streamOps
    let old = connection
    // The old stream is closed before anything for the next server starts.
    await pendingOps?.value
    await old?.closeStream()
    machine = nil
    connection = nil
    connectedID = nil
    lastError = nil
    lastEventAt = nil
    streamHeld = false
    pendingActivationEvent = false
    handshakeStartedAt = nil
  }

  /// Cancels the handshake and every in-flight read.
  private func cancelWork() {
    handshakeTask?.cancel()
    handshakeTask = nil
    for (_, task) in inFlight { task.cancel() }
    inFlight = [:]
  }

  private func reloadAfterUnavailable() async {
    let result = await registry.load()
    if case .unavailable(let error, _) = result {
      lastStoreError = error
      return
    }
    loadUnavailable = false
    lastStoreError = nil
    await apply(result.snapshot)
  }
}

// MARK: - Effect executor

extension ConnectionStore {
  /// Feeds one event to the machine with `now = time.now()`, publishes state, runs the returned effects in order.
  func dispatch(_ event: ConnectionEvent) {
    guard var machine else { return }
    let effects = machine.handle(event, now: time.now())
    self.machine = machine
    let dropped = effects.contains {
      if case .log(.dropped) = $0.action { return true }
      return false
    }

    machineState = machine.state
    let kind = machine.stateKind
    if kind != lastKind {
      lastKind = kind
      stateSince = dependencies.wallClock()
      if kind != "loading" { endColdLaunch() }
    }
    if !dropped {
      if let error = Self.failure(in: event, machine: machine) { lastError = error }
      if case .stream(_, .tick) = event { lastEventAt = dependencies.wallClock() }
    }
    for effect in effects { run(effect) }
  }

  /// The failure an event reports, if any (never `.cancelled`).
  private static func failure(in event: ConnectionEvent, machine: ConnectionMachine) -> PulseError? {
    let error: PulseError?
    switch event {
    case .handshakeCompleted(_, .failed(let e)): error = e
    case .handshakeCompleted(_, .incompatible(let side)):
      error = .incompatible(side == .updateApp ? .clientTooOld : .serverTooOld)
    case .readCompleted(_, _, .failed(let e)): error = e
    case .stream(_, .closed(.failed(let e))): error = e
    default: error = nil
    }
    return error == .cancelled ? nil : error
  }

  /// Runs one effect if `effect.generation == generation`; otherwise drops it.
  func run(_ effect: ConnectionEffect) {
    guard effect.generation == generation, let connection else { return }
    let g = effect.generation
    switch effect.action {
    case .runHandshake:
      handshakeTask?.cancel()
      handshakeStartedAt = time.now()
      let server = connectedID
      // Resolved on the main actor, once per handshake, for the active server only. Non-nil only for the push server.
      let credential = server.flatMap { credentialProvider?.credential(for: $0) }
      handshakeTask = Task { @MainActor [weak self] in
        let (result, raw) = await connection.handshake(credential: credential)
        guard let self, g == self.generation else { return }
        if let started = self.handshakeStartedAt { self.lastHandshakeDuration = started.duration(to: self.time.now()) }
        self.lastHandshakeRaw = raw
        self.dispatch(.handshakeCompleted(g, result))
        if let server { self.persistHandshake(raw, sentCredential: credential != nil, for: server) }
      }

    case .cancelHandshake:
      handshakeTask?.cancel()

    case .fetch(let view):
      let key = UUID()
      inFlight[key] = Task { @MainActor [weak self] in
        let outcome = await connection.read(view)
        guard let self else { return }
        self.inFlight[key] = nil
        self.dispatch(.readCompleted(g, view, outcome))
      }

    case .openStream(let lastEventID):
      chainStreamOp { [weak self] in
        guard let self, g == self.generation else { return }
        if self.streamHeld {
          // Never replace a held instance; it reconnects itself.
          await connection.bringStreamReconnectForward()
          return
        }
        await connection.closeStream()
        let signals = await connection.openStream(lastEventID: lastEventID)
        guard g == self.generation else { return }
        self.streamHeld = true
        self.streamTask = Task { @MainActor [weak self] in
          for await signal in signals {
            guard let self, !Task.isCancelled else { return }
            self.dispatch(.stream(g, signal))
          }
        }
      }

    case .closeStream:
      chainStreamOp { [weak self] in
        self?.streamTask?.cancel()
        self?.streamTask = nil
        await connection.closeStream()
        self?.streamHeld = false
      }

    case .bringStreamReconnectForward:
      chainStreamOp { await connection.bringStreamReconnectForward() }

    case .scheduleTimer(let id, let delay):
      timers[id]?.task.cancel()
      timerSeq += 1
      let token = timerSeq
      let clock = dependencies.clock
      let task = Task { @MainActor [weak self] in
        do { try await clock.sleep(for: delay) } catch { return }
        self?.timerFired(id, token: token, generation: g)
      }
      timers[id] = (token, task)

    case .cancelTimer(let id):
      timers[id]?.task.cancel()
      timers[id] = nil

    case .notifyViewsChanged(let views):
      for view in views {
        for continuation in identitySubscribers[view, default: [:]].values { continuation.yield(()) }
      }

    case .log(let event):
      log(event, generation: g)
    }
  }

  /// Registered `identityChanged(_:)` subscribers for `view`.
  func subscriberCount(_ view: ViewKind) -> Int { identitySubscribers[view]?.count ?? 0 }

  private func timerFired(_ id: TimerID, token: UInt64, generation g: Generation) {
    guard timers[id]?.token == token else { return }
    timers[id] = nil
    dispatch(.timerFired(g, id))
  }

  /// Chains a stream open/close so they never overlap.
  private func chainStreamOp(_ body: @escaping @MainActor () async -> Void) {
    let previous = streamOps
    streamOps = Task { @MainActor in
      await previous?.value
      await body()
    }
  }

  /// Records a non-cancelled handshake: in memory at once, then on the lane.
  /// When no credential was sent, the previous write hint is carried forward.
  private func persistHandshake(_ raw: Result<SessionPayload, PulseError>, sentCredential: Bool, for id: ServerID) {
    guard var record = HandshakeRecord(session: raw, sentCredential: sentCredential, at: dependencies.wallClock())
    else { return }
    if !sentCredential, record.device == nil {
      record.device = server(id)?.lastHandshake?.device
    }
    handshakeOverlay[id] = record
    if let index = servers.firstIndex(where: { $0.id == id }) {
      servers[index].lastHandshake = record
      if active?.id == id { active = servers[index] }
    }
    Task { @MainActor [weak self] in
      guard let self else { return }
      await self.recordHandshake(record, for: id)
      if self.handshakeOverlay[id] == record { self.handshakeOverlay[id] = nil }
    }
  }

  private func endColdLaunch() {
    guard let state = coldLaunch else { return }
    coldLaunch = nil
    let handshakeMs = lastHandshakeDuration.map(Self.milliseconds) ?? -1
    let firstStateMs = startedAt.map { Self.milliseconds($0.duration(to: time.now())) } ?? -1
    signposter.endInterval("coldLaunch", state, "handshakeMs=\(handshakeMs) firstStateMs=\(firstStateMs)")
  }

  static func milliseconds(_ d: Duration) -> Int {
    Int(d.components.seconds * 1000 + d.components.attoseconds / 1_000_000_000_000_000)
  }
}

// MARK: - Network path

extension ConnectionStore {
  private func startPathObserver() {
    guard let observer = dependencies.pathObserver, presence != .background else { return }
    lastPath = nil
    observer.start { [weak self] snapshot in
      Task { @MainActor in self?.pathChanged(snapshot) }
    }
  }

  /// Handles one path snapshot from the observer.
  func pathChanged(_ snapshot: NetworkPathSnapshot) {
    let previous = lastPath
    lastPath = snapshot
    guard snapshot.isReconnectWorthyChange(from: previous), presence != .background else { return }
    connectionLog.info("""
      connection.path-change status=\("satisfied", privacy: .public) \
      expensive=\(snapshot.isExpensive, privacy: .public)
      """)
    dispatch(.pathChanged)
  }
}

// MARK: - Logging

extension ConnectionStore {
  private func log(_ event: ConnectionLogEvent, generation g: Generation) {
    let server = connectedID?.description ?? "none"
    switch event {
    case .transition(let from, let to, let reason):
      connectionLog.notice("""
        state.transition server=\(server, privacy: .public) from=\(from, privacy: .public) \
        to=\(to, privacy: .public) reason=\(reason, privacy: .public) generation=\(g.raw, privacy: .public)
        """)
    case .retry(let trigger, let attempt, let delay):
      connectionLog.info("""
        connection.retry server=\(server, privacy: .public) trigger=\(trigger.rawValue, privacy: .public) \
        attempt=\(attempt, privacy: .public) delayMs=\(Self.milliseconds(delay), privacy: .public)
        """)
    case .handshakeStart(let reason):
      let trigger: String
      switch reason {
      case .activation: trigger = hasActivatedOnce ? "switch" : "launch"
      case .foreground: trigger = "foreground"
      case .retry, .decodeCheck: trigger = "recovery"
      case .operatorRetry: trigger = "operatorRetry"
      }
      if reason == .activation { hasActivatedOnce = true }
      handshakeLog.info("handshake.start server=\(server, privacy: .public) trigger=\(trigger, privacy: .public)")
    case .handshakeOutcome(let name):
      var outcome = name
      var contract = "none"
      var capabilities = ""
      if let raw = lastHandshakeRaw {
        if let record = HandshakeRecord(session: raw, at: dependencies.wallClock()) {
          outcome = record.outcome.rawValue
          contract = record.contract?.description ?? "none"
          capabilities = record.capabilities.joined(separator: ",")
        }
      }
      let durationMs = lastHandshakeDuration.map(Self.milliseconds) ?? 0
      handshakeLog.notice("""
        handshake.outcome server=\(server, privacy: .public) outcome=\(outcome, privacy: .public) \
        contract=\(contract, privacy: .public) capabilities=\(capabilities, privacy: .public) \
        durationMs=\(durationMs, privacy: .public)
        """)
    case .dropped:
      break
    }
  }
}

// MARK: - HandshakeRecord

extension HandshakeRecord {
  /// Convenience: wraps `outcome` in `.known(_)`.
  public init(outcome: Outcome, contract: ContractVersion?, capabilities: [ServerCapability], at: Date) {
    self.init(outcome: .known(outcome), contract: contract, capabilities: capabilities, at: at)
  }

  /// The record for a session result, or `nil` for `.cancelled` (nothing to record).
  /// - Parameter sentCredential: whether `X-Pulse-Device` was sent on this request. When it was, a success records
  ///   the device write hint: the session's `device` block, or, without one, `credential-not-received` (the server
  ///   advertises `writes`, so something dropped the header) or `unsupported` (it does not).
  public init?(
    session result: Result<SessionPayload, PulseError>,
    sentCredential: Bool = false,
    requirement: ContractRequirement = .current,
    at: Date
  ) {
    switch result {
    case .success(let session):
      let outcome: Outcome
      switch Compatibility.decide(client: requirement, session: session) {
      case .compatible: outcome = .compatible
      case .serverTooOld: outcome = .serverTooOld
      case .clientTooOld: outcome = .clientTooOld
      }
      let capabilities = session.contract?.capabilities ?? []
      let device: DeviceWriteHintRecord?
      if let block = session.device {
        device = DeviceWriteHintRecord(block, at: at)
      } else if sentCredential {
        let denial = capabilities.contains(KnownCapability.writes)
          ? DeviceWriteHintRecord.Denial.credentialNotReceived
          : DeviceWriteHintRecord.Denial.unsupported
        device = DeviceWriteHintRecord(ack: false, silence: false, denial: denial, at: at)
      } else {
        device = nil
      }
      self.init(outcome: .known(outcome), contract: session.contract?.version,
                capabilities: capabilities, at: at, device: device)
    case .failure(let error):
      let outcome: Outcome
      switch error {
      case .cancelled: return nil
      case .unreachable, .timeout: outcome = .unreachable
      case .certificateUntrusted: outcome = .certificateNotTrusted
      case .nonPulse: outcome = .nonPulse
      case .notReady: outcome = .serverStarting
      case .server, .bundle, .decoding: outcome = .serverUnhealthy
      case .incompatible(.compatible): outcome = .compatible
      case .incompatible(.serverTooOld): outcome = .serverTooOld
      case .incompatible(.clientTooOld): outcome = .clientTooOld
      }
      self.init(outcome: outcome, contract: nil, capabilities: [], at: at)
    }
  }
}

// MARK: - HandshakeCredentialProvider

/// Supplies the device credential to send on a server's handshake. Only the push server returns non-nil.
public protocol HandshakeCredentialProvider: Sendable {
  /// The credential for `server`, or nil to send none.
  @MainActor func credential(for server: ServerID) -> DeviceCredential?
}

// MARK: - ServerConnection

/// The I/O the executor needs for one server. Tests substitute a scripted fake.
protocol ServerConnection: Sendable {
  /// The underlying client, exposed as `ConnectionStore.client`.
  var client: PulseClient { get }
  /// Session request, classified. Sends `X-Pulse-Device` when `credential` is non-nil. Also returns the raw result so
  /// the store can build the `HandshakeRecord`.
  func handshake(credential: DeviceCredential?) async -> (result: HandshakeResult, raw: Result<SessionPayload, PulseError>)
  /// One current-view read. Inherits cancellation.
  func read(_ view: ViewKind) async -> ReadOutcome
  /// Creates a fresh `EventStream`, holds it, starts it and returns its `signals`. Called only when no instance is
  /// held.
  func openStream(lastEventID: String?) async -> AsyncStream<StreamSignal>
  /// Closes the held stream, if any, waits until it has closed, and drops it.
  func closeStream() async
  /// Asks the held stream to bring a pending reconnect forward; a no-op when none is held.
  func bringStreamReconnectForward() async
}

/// Production adapter over `PulseClient` and `EventStream`.
/// `@unchecked Sendable`: the only mutable state, `stream`, is confined to `streamLock`.
final class PulseServerConnection: ServerConnection, @unchecked Sendable {
  let client: PulseClient
  private let streamLock = NSLock()
  private var stream: EventStream?

  init(server: SavedServer, transport: TransportPolicy) {
    self.client = PulseClient(baseURL: server.baseURL, transport: transport)
  }

  func handshake(credential: DeviceCredential?) async
    -> (result: HandshakeResult, raw: Result<SessionPayload, PulseError>) {
    do throws(PulseError) {
      let session = try await client.session(announcing: .current, credential: credential)
      if let side = Compatibility.decide(client: .current, session: session).sideToUpdate {
        return (.incompatible(side), .success(session))
      }
      return (.compatible(capabilities: session.contract?.capabilities ?? []), .success(session))
    } catch {
      return (.failed(error), .failure(error))
    }
  }

  func read(_ view: ViewKind) async -> ReadOutcome {
    do throws(PulseError) {
      switch view {
      case .overview:
        let response = try await client.overviewResponse()
        return .succeeded(hasETag: !response.lacksETag)
      case .alerts: _ = try await client.alerts()
      case .estate: _ = try await client.estate()
      case .timeline: _ = try await client.timeline()
      }
      return .succeeded(hasETag: true)
    } catch {
      return .failed(error)
    }
  }

  func openStream(lastEventID: String?) async -> AsyncStream<StreamSignal> {
    let fresh = client.events(lastEventID: lastEventID)
    streamLock.withLock { stream = fresh }
    await fresh.start()
    return fresh.signals
  }

  func closeStream() async {
    let held = streamLock.withLock { () -> EventStream? in
      defer { stream = nil }
      return stream
    }
    await held?.close()
  }

  func bringStreamReconnectForward() async {
    let held = streamLock.withLock { stream }
    await held?.bringReconnectForward()
  }
}
