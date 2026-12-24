import Foundation
import PulseKit
import PulseTestSupport
import Synchronization
@testable import ConnectionStore

/// One observable call on a scripted connection, tagged with the server's address.
enum ConnectionCall: Sendable, Equatable {
  case handshake(URL)
  case read(URL, ViewKind)
  case openStream(URL, lastEventID: String?)
  /// `closeStream()` was called and has returned.
  case closeStreamReturned(URL)
  case bringForward(URL)
}

/// State shared by every fake connection of one harness.
final class ConnectionLedger: Sendable {
  let calls = Recorder<ConnectionCall>()
  /// The credential sent on each handshake, in order (`nil` when none was sent), with the address.
  let sentCredentials = Recorder<(url: URL, credential: String?)>()
  /// Every `closeStream()` call, recorded when it starts.
  let closeStreamEntered = Recorder<URL>()
  private let streams = Mutex<(open: Int, maxOpen: Int, openCalls: Int, maxOpenCalls: Int)>((0, 0, 0, 0))

  /// Streams currently open across every server.
  var openStreams: Int { streams.withLock { $0.open } }
  /// The most streams ever open at once.
  var maxOpenStreams: Int { streams.withLock { $0.maxOpen } }
  /// The most `openStream` calls ever outstanding at once.
  var maxOutstandingOpens: Int { streams.withLock { $0.maxOpenCalls } }

  func beginOpen() {
    streams.withLock { s in s.openCalls += 1; s.maxOpenCalls = max(s.maxOpenCalls, s.openCalls) }
  }
  func endOpen() {
    streams.withLock { s in s.openCalls -= 1; s.open += 1; s.maxOpen = max(s.maxOpen, s.open) }
  }
  func closed() { streams.withLock { $0.open -= 1 } }

  func count(_ predicate: (ConnectionCall) -> Bool) -> Int { calls.values.filter(predicate).count }
}

/// A scripted `ServerConnection`: handshakes and reads return scripted results (optionally held on a gate), and
/// streams are `AsyncStream`s the test drives with `send(_:)`.
final class FakeConnection: ServerConnection, Sendable {
  struct Script: Sendable {
    var handshake: HandshakeResult = .compatible(capabilities: [])
    var read: ReadOutcome = .succeeded(hasETag: true)
    /// Held reads wait for this gate.
    var readGate: Gate?
    /// Held handshakes wait for this gate.
    var handshakeGate: Gate?
    /// The session's `device` block on a compatible handshake.
    var device: SessionDevice?
    /// A held `closeStream()` waits for this gate.
    var closeGate: Gate?
  }

  let client: PulseClient
  let baseURL: URL
  private let ledger: ConnectionLedger
  private let state: Mutex<(script: Script, stream: AsyncStream<StreamSignal>.Continuation?, cancelledReads: Int)>

  init(baseURL: URL, script: Script, ledger: ConnectionLedger) {
    self.baseURL = baseURL
    self.client = PulseClient(baseURL: baseURL)
    self.ledger = ledger
    self.state = Mutex((script, nil, 0))
  }

  /// Reads that finished after their task was cancelled.
  var cancelledReads: Int { state.withLock { $0.cancelledReads } }
  var hasStream: Bool { state.withLock { $0.stream != nil } }

  func update(_ change: (inout Script) -> Void) { state.withLock { change(&$0.script) } }

  /// Yields a signal on the held stream; returns `false` when none is held.
  @discardableResult
  func send(_ signal: StreamSignal) -> Bool {
    guard let continuation = state.withLock({ $0.stream }) else { return false }
    continuation.yield(signal)
    return true
  }

  func handshake(credential: DeviceCredential?) async
    -> (result: HandshakeResult, raw: Result<SessionPayload, PulseError>) {
    ledger.calls.append(.handshake(baseURL))
    ledger.sentCredentials.append((baseURL, credential?.revealForAuthorization()))
    let script = state.withLock { $0.script }
    await script.handshakeGate?.wait()
    if Task.isCancelled { return (.failed(.cancelled), .failure(.cancelled)) }
    switch script.handshake {
    case .compatible(let caps):
      return (script.handshake, .success(Self.session(major: 1, minor: 0, capabilities: caps, device: script.device)))
    case .incompatible(.updateApp):
      return (script.handshake, .success(Self.session(major: 2, minor: 0, capabilities: [])))
    case .incompatible(.updateServer):
      return (script.handshake, .success(Self.session(major: 0, minor: 0, capabilities: [])))
    case .failed(let error):
      return (script.handshake, .failure(error))
    }
  }

  func read(_ view: ViewKind) async -> ReadOutcome {
    ledger.calls.append(.read(baseURL, view))
    let script = state.withLock { $0.script }
    await script.readGate?.wait()
    if Task.isCancelled {
      state.withLock { $0.cancelledReads += 1 }
      return .failed(.cancelled)
    }
    return script.read
  }

  func openStream(lastEventID: String?) async -> AsyncStream<StreamSignal> {
    ledger.beginOpen()
    ledger.calls.append(.openStream(baseURL, lastEventID: lastEventID))
    await Task.yield()
    let (stream, continuation) = AsyncStream<StreamSignal>.makeStream()
    state.withLock { $0.stream = continuation }
    ledger.endOpen()
    continuation.yield(.opened)
    return stream
  }

  func closeStream() async {
    ledger.closeStreamEntered.append(baseURL)
    await state.withLock { $0.script.closeGate }?.wait()
    let held = state.withLock { s -> AsyncStream<StreamSignal>.Continuation? in
      defer { s.stream = nil }
      return s.stream
    }
    if let held {
      await Task.yield()
      held.yield(.closed(.cancelled))
      held.finish()
      ledger.closed()
    }
    ledger.calls.append(.closeStreamReturned(baseURL))
  }

  func bringStreamReconnectForward() async {
    ledger.calls.append(.bringForward(baseURL))
  }

  static func session(major: Int, minor: Int, capabilities: [String], device: SessionDevice? = nil) -> SessionPayload {
    SessionPayload(
      authMode: .known(.none),
      capabilities: SessionCapabilities(ack: false, proposeEstateEdit: false, silence: false),
      contract: SessionContract(major: major, minor: minor, capabilities: capabilities),
      identity: nil,
      device: device)
  }
}

/// The fakes a harness has made, by address.
final class FakeRegistry: Sendable {
  let items = Mutex<[URL: FakeConnection]>([:])
}

/// A `ConnectionStore` over in-memory storage, a `TestClock` and scripted connections.
@MainActor
final class StoreHarness {
  let clock = TestClock()
  let ledger = ConnectionLedger()
  let secure: InMemorySecureStore
  let store: ConnectionStore
  private let fakes = FakeRegistry()
  private let scripts: [URL: FakeConnection.Script]

  /// - Parameters:
  ///   - servers: seeded `https://pulse<n>.example.com` servers; the first is active.
  ///   - scripts: per-server scripts by seed number.
  ///   - record: when set, the saved list is exactly this record (its servers must use the seed addresses).
  init(servers: [Int] = [1], scripts: [Int: FakeConnection.Script] = [:], record: ServerListRecord? = nil) {
    if let record, let bytes = try? record.encoded() {
      secure = InMemorySecureStore(items: [ServerListRecord.account: bytes])
    } else {
      secure = InMemorySecureStore.seeded(servers: servers.map { (RegistryFixtures.url($0), nil) })
    }
    let scriptsByURL = Dictionary(uniqueKeysWithValues: scripts.map { (RegistryFixtures.url($0.key), $0.value) })
    self.scripts = scriptsByURL
    let fakes = self.fakes
    let ledger = self.ledger
    let clock = self.clock
    store = ConnectionStore(dependencies: .init(
      secureStore: secure,
      clock: clock,
      wallClock: clock.wallClock(base: Date(timeIntervalSince1970: 1_795_132_800)),
      makeConnection: { server in
        let fake = FakeConnection(
          baseURL: server.baseURL, script: scriptsByURL[server.baseURL] ?? .init(), ledger: ledger)
        fakes.items.withLock { $0[server.baseURL] = fake }
        return fake
      },
      transport: .httpsOnly,
      makeReconnectPolicy: { ReconnectPolicy(floor: .seconds(10), cap: .seconds(10)) },
      makeRandomSource: { SeededRandomSource(seed: 7) },
      pathObserver: nil))
  }

  /// The latest connection made for seed `n`.
  func fake(_ n: Int) -> FakeConnection? { fakes.items.withLock { $0[RegistryFixtures.url(n)] } }

  func id(_ n: Int) -> ServerID? { store.server(withBaseURL: RegistryFixtures.url(n))?.id }

  /// Starts the store and enters the foreground.
  func launch() async {
    await store.start()
    store.sceneDidBecomeActive()
  }

  /// Polls (bounded) until `condition` holds on the main actor.
  func settle(_ condition: @MainActor () -> Bool) async -> Bool {
    for _ in 0..<20_000 {
      if condition() { return true }
      await Task.yield()
    }
    return condition()
  }

  /// Settles until seed `n`'s stream is open and the state is live (after a tick).
  func waitLive(_ n: Int) async -> Bool {
    guard await settle({ self.fake(n)?.hasStream == true }) else { return false }
    _ = await settle({ self.ledger.count { $0 == .read(RegistryFixtures.url(n), .overview) } > 0 })
    fake(n)?.send(.tick(id: "1", LiveTick(identities: ["overview": "o1"])))
    return await settle({ if case .live = self.store.state { true } else { false } })
  }

  func index(of call: ConnectionCall) -> Int? { ledger.calls.values.firstIndex(of: call) }
}
