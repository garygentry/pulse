import AppShell
@testable import ConnectionStore
import Synchronization
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
@testable import Notifications

/// A push-capable PulseMock on loopback, an in-memory `ConnectionStore` that allows exactly its host:port, and a
/// `PushController` built directly over them with a stub platform. Tests read `hooks` through `events`.
@MainActor
final class PushMockHarness {
  let mock: MockServer
  /// Extra mocks, one per extra server, in the order given to `start`.
  let extraMocks: [MockServer]
  /// The Keychain fake behind `store`; can fail writes.
  let secure: FailableSecureStore
  let store: ConnectionStore
  let platform: NotificationsPlatform
  let controller: PushController
  let notices: NoticeCenter
  let suiteName: String
  /// What the stub hooks saw, in order.
  private(set) var events: [String] = []
  /// Identity changes the controller published.
  private(set) var published: [DeviceIdentityChange] = []
  /// Runs inside the `cleanUp` hook (to observe state at that moment).
  var onCleanUp: @MainActor () -> Void = {}
  /// Runs inside the `published` hook.
  var onPublished: @MainActor (DeviceIdentityChange) -> Void = { _ in }
  /// The value `isForeground` answers.
  var isForeground = true
  private var sink: ForwardingSink?

  /// The fixed wall-clock instant the stub platform answers.
  nonisolated static let now = Date(timeIntervalSince1970: 1_810_000_000)

  /// Starts the mock (push capability on unless `capability` is false) and the store, and builds the controller.
  /// `pushHold` is how long a `timeout` selection holds the reply before closing.
  static func start(scenarios: [MockOperation: String] = [:], capability: Bool = true,
                    pushHold: Duration = MockServer.Configuration.defaultPushHold,
                    registrar: (any RemoteRegistrar)? = nil, clock: any Clock<Duration> = ContinuousClock(),
                    nickname: String = "pulse-a",
                    extraServers: [String] = []) async throws -> PushMockHarness {
    let mock = try await MockServer.start(configuration: .init(
      scenarios: scenarios, pushCapability: capability, pushHold: pushHold))
    var extraMocks: [MockServer] = []
    for _ in extraServers {
      extraMocks.append(try await MockServer.start(configuration: .init(pushCapability: capability)))
    }
    let all = [mock] + extraMocks
    let allowance = DebugTransportAllowance(
      loopbackEndpoints: Set(all.map { DebugTransportAllowance.LoopbackEndpoint(host: "127.0.0.1", port: Int($0.port)) }))
    let seeds: [(baseURL: URL, nickname: String?)] =
      zip(all, [nickname] + extraServers).map { ($0.0.baseURL, $0.1) }
    let secure = FailableSecureStore(inner: InMemorySecureStore.seeded(servers: seeds))
    let store = ConnectionStore(dependencies: ConnectionStore.Dependencies(
      secureStore: secure, clock: ContinuousClock(), wallClock: { Date() },
      makeConnection: { PulseServerConnection(server: $0, transport: .debug(allowance)) },
      transport: .debug(allowance), makeReconnectPolicy: { ReconnectPolicy() },
      makeRandomSource: { SystemRandomSource() }, pathObserver: nil))
    await store.start()
    let suiteName = "test.push.\(UUID().uuidString)"
    var platform = StubPlatform.make(clock: clock, wallClock: { PushMockHarness.now }, suiteName: suiteName)
    if let registrar { platform.registrar = registrar }
    return PushMockHarness(mock: mock, extraMocks: extraMocks, secure: secure, store: store, platform: platform,
                           suiteName: suiteName)
  }

  private init(mock: MockServer, extraMocks: [MockServer], secure: FailableSecureStore, store: ConnectionStore,
               platform: NotificationsPlatform, suiteName: String) {
    self.mock = mock
    self.extraMocks = extraMocks
    self.secure = secure
    self.store = store
    self.platform = platform
    self.suiteName = suiteName
    notices = NoticeCenter()
    controller = PushController(
      store: store, pairingStore: PairingStore(attachments: store.attachments),
      pushDefaultsStore: PushDefaultsStore(defaults: platform.defaults), notices: notices, platform: platform,
      background: BackgroundRefresh(scheduler: platform.scheduler, wallClock: platform.wallClock))
    controller.hooks = .init(
      changed: {},
      published: { [weak self] change in
        self?.events.append("published")
        self?.published.append(change)
        self?.onPublished(change)
      },
      cleanUp: { [weak self] in
        self?.events.append("cleanUp")
        self?.onCleanUp()
      },
      permissionObserved: { _ in },
      isForeground: { [weak self] in self?.isForeground ?? false },
      postRemovedNotice: { [weak self] in self?.events.append("postRemovedNotice") })
  }

  /// The first saved server (the main mock's).
  var serverID: ServerID { store.servers[0].id }
  /// The saved server with this nickname.
  func server(named nickname: String) -> SavedServer { store.servers.first { $0.nickname == nickname }! }
  var key: PushServerKey { PushServerKey(serverID) }
  var pairingStore: PairingStore { controller.pairingStore }
  var defaults: PushDefaultsStore { controller.pushDefaultsStore }

  /// Seeds the placeholder pairing and puts the machine in `.registered` (or `.suspended`) for it, as start-up would.
  /// The placeholder APNs token is installed in memory unless `token` is false.
  func seedAndLocate(confirmed: Bool = true, suspended: Bool = false, token: Bool = true) async throws {
    var record = try PairingFixtures.seedPairing(store: store, server: serverID, confirmed: confirmed)
    if suspended {
      record.capabilitySuspended = true
      try pairingStore.update(record, for: serverID)
    }
    if token {
      controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    }
    let key = self.key
    await controller.lane.run { [controller] in
      var ticket = Ticket(generation: controller.machine.generation)
      await controller.dispatch(.located(key, suspended: suspended), ticket: &ticket, op: "test")
    }
  }

  /// Attaches a sink that forwards registrar callbacks to the controller (as the coordinator does).
  func attachSink() {
    let sink = ForwardingSink(controller: controller)
    self.sink = sink
    controller.platform.registrar.attach(sink: sink)
  }

  /// Records the controller's mock requests for `operation`.
  func requests(_ operation: ContractOperation) -> [MockRequestRecord] {
    mock.requests.filter { $0.operation == operation }
  }

  /// The current record, read fresh from the Keychain.
  func storedRecord() throws -> PairingRecord? { try pairingStore.record(for: serverID) }

  /// Stops the mock and removes the defaults suite.
  func stop() async {
    await mock.stop()
    for extra in extraMocks { await extra.stop() }
    UserDefaults().removePersistentDomain(forName: suiteName)
  }
}

/// Forwards APNs results to the controller, as the coordinator does.
@MainActor
final class ForwardingSink: APNsTokenSink {
  let controller: PushController
  init(controller: PushController) { self.controller = controller }

  func didReceiveAPNsToken(_ token: Data) {
    controller.setAPNsToken(token, hex: PushController.hex(token))
    controller.tokenWaiter.deliver(token)
  }

  func didFailAPNs(_ error: any Error) { controller.tokenWaiter.deliver(nil) }
}

/// Polls `condition` on the main actor for up to `seconds` of real time (network-bound waits).
@MainActor
func mainWithin(seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
  let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
  while ContinuousClock.now < deadline {
    if condition() { return true }
    try? await Task.sleep(for: .milliseconds(10))
  }
  return condition()
}

/// A registrar that never answers.
struct SilentRegistrar: RemoteRegistrar {
  @MainActor func register() {}
}

extension PushController {
  /// What the coordinator does on a token callback: stores it, wakes waiters, and requests a refresh when it differs
  /// from the confirmed one.
  func simulateTokenCallback(_ token: Data) {
    let hex = PushController.hex(token)
    setAPNsToken(token, hex: hex)
    tokenWaiter.deliver(token)
    if let record, hex != record.confirmedApnsTokenHex { perform(.tokenChanged(token)) }
  }
}

/// The in-memory Keychain fake, with writes failable by account suffix.
final class FailableSecureStore: SecureStore {
  let inner: InMemorySecureStore
  private let failing = Mutex<Set<String>>([])
  private let failingReads = Mutex<Set<String>>([])
  private let written = Mutex<[String]>([])

  init(inner: InMemorySecureStore) { self.inner = inner }

  /// Every later write to an account ending with `suffix` fails.
  func failWrites(endingWith suffix: String) { failing.withLock { _ = $0.insert(suffix) } }
  /// Every later read of an account ending with `suffix` fails.
  func failReads(endingWith suffix: String) { failingReads.withLock { _ = $0.insert(suffix) } }
  /// Reads succeed again (the Keychain became readable, as after first unlock).
  func clearReadFailures() { failingReads.withLock { $0.removeAll() } }
  /// How many successful writes went to accounts ending with `suffix`.
  func writeCount(endingWith suffix: String) -> Int { written.withLock { $0.filter { $0.hasSuffix(suffix) }.count } }

  func read(account: String) throws(StoreError) -> Data? {
    if failingReads.withLock({ s in s.contains { account.hasSuffix($0) } }) { throw .keychain(-25308) }
    return try inner.read(account: account)
  }
  func write(_ data: Data, account: String) throws(StoreError) {
    if failing.withLock({ s in s.contains { account.hasSuffix($0) } }) { throw .keychain(-25299) }
    try inner.write(data, account: account)
    written.withLock { $0.append(account) }
  }
  func delete(account: String) throws(StoreError) { try inner.delete(account: account) }
  func accounts(withPrefix prefix: String) throws(StoreError) -> [String] {
    try inner.accounts(withPrefix: prefix)
  }
}
