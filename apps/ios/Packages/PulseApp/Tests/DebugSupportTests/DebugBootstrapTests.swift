import Foundation
import Testing
import ConnectionStore
import PulseKit
import PulseTestSupport
@testable import DebugSupport

/// Drives `DebugBootstrap` against an in-memory store. Mock URLs point at loopback ports nothing listens on; the
/// tests assert ordering and selection, never connection outcomes.
@MainActor
@Suite(.timeLimit(.minutes(1))) struct DebugBootstrapTests {
  private static let seed = URL(string: "https://pulse.example.com")!
  private static let first = URL(string: "http://127.0.0.1:9")!
  private static let second = URL(string: "http://127.0.0.1:19")!

  private final class Journal {
    var events: [String] = []
    var serverCountAfterStart: Int?
  }

  private func makeStore(seeded: Bool, arguments: DebugLaunchArguments) -> ConnectionStore {
    ConnectionStore.inMemory(
      servers: seeded ? [(baseURL: Self.seed, nickname: nil)] : [],
      clock: TestClock(),
      transport: arguments.transportPolicy)
  }

  /// The add step the app target supplies, minus the handshake: save and activate unless already saved.
  private func run(_ arguments: DebugLaunchArguments, store: ConnectionStore, journal: Journal) async {
    await DebugBootstrap(arguments: arguments).run(
      store: store,
      start: {
        journal.events.append("start")
        await store.start()
        journal.serverCountAfterStart = store.servers.count
      },
      addMock: { url in
        journal.events.append("add \(url.absoluteString)")
        _ = try? await store.add(baseURL: url, handshake: nil, activate: true)
      })
  }

  private func args(_ list: String...) -> DebugLaunchArguments { .parse(["/Pulse"] + list) }

  @Test("Reset runs before start(): the seeded server is gone at the first load")
  func resetBeforeStart() async {
    let arguments = args("-PulseResetState")
    let store = makeStore(seeded: true, arguments: arguments)
    let journal = Journal()
    await run(arguments, store: store, journal: journal)
    #expect(journal.events == ["start"])
    #expect(journal.serverCountAfterStart == 0)
    #expect(store.servers.isEmpty)
    #expect(store.isLoaded)
  }

  @Test("Without reset the seeded server loads")
  func noResetKeepsSeed() async {
    let arguments = args()
    let store = makeStore(seeded: true, arguments: arguments)
    let journal = Journal()
    await run(arguments, store: store, journal: journal)
    #expect(journal.serverCountAfterStart == 1)
    #expect(store.servers.map(\.baseURL) == [Self.seed])
  }

  @Test("Adds run after start, in argument order; the last ends active")
  func addsInOrder() async {
    let arguments = args("-PulseResetState",
                         "-PulseDebugMockServer", Self.first.absoluteString,
                         "-PulseDebugMockServer", Self.second.absoluteString)
    let store = makeStore(seeded: false, arguments: arguments)
    let journal = Journal()
    await run(arguments, store: store, journal: journal)
    #expect(journal.events == ["start", "add \(Self.first.absoluteString)", "add \(Self.second.absoluteString)"])
    #expect(store.servers.map(\.baseURL) == [Self.first, Self.second])
    #expect(store.active?.baseURL == Self.second)
  }

  @Test("prepareMock runs before addMock for each URL, in argument order")
  func prepareBeforeEachAdd() async {
    let arguments = args("-PulseResetState",
                         "-PulseDebugMockServer", Self.first.absoluteString,
                         "-PulseDebugMockServer", Self.second.absoluteString)
    let store = makeStore(seeded: false, arguments: arguments)
    let journal = Journal()
    await DebugBootstrap(arguments: arguments).run(
      store: store,
      start: {
        journal.events.append("start")
        await store.start()
      },
      prepareMock: { url in journal.events.append("prepare \(url.absoluteString)") },
      addMock: { url in
        journal.events.append("add \(url.absoluteString)")
        _ = try? await store.add(baseURL: url, handshake: nil, activate: true)
      })
    #expect(journal.events == [
      "start",
      "prepare \(Self.first.absoluteString)", "add \(Self.first.absoluteString)",
      "prepare \(Self.second.absoluteString)", "add \(Self.second.absoluteString)",
    ])
    #expect(store.active?.baseURL == Self.second)
  }

  @Test("The default prepareMock is a no-op: adds still run in order and nothing else is recorded")
  func defaultPrepareIsNoOp() async {
    let arguments = args("-PulseResetState", "-PulseDebugMockServer", Self.first.absoluteString)
    let store = makeStore(seeded: false, arguments: arguments)
    let journal = Journal()
    await run(arguments, store: store, journal: journal)   // the helper omits prepareMock
    #expect(journal.events == ["start", "add \(Self.first.absoluteString)"])
    #expect(store.servers.map(\.baseURL) == [Self.first])
  }

  @Test("The last URL ends active even when it was already saved")
  func lastAlreadySavedBecomesActive() async throws {
    let arguments = args("-PulseDebugMockServer", Self.first.absoluteString,
                         "-PulseDebugMockServer", Self.second.absoluteString)
    let store = ConnectionStore.inMemory(
      servers: [(baseURL: Self.second, nickname: nil)], clock: TestClock(), transport: arguments.transportPolicy)
    let journal = Journal()
    await run(arguments, store: store, journal: journal)
    // `second` was saved before launch; adding `first` made `first` active, then the bootstrap switched back.
    #expect(Set(store.servers.map(\.baseURL)) == [Self.first, Self.second])
    #expect(store.active?.baseURL == Self.second)
  }

  @Test("The override is applied when a server is active")
  func overrideWithServer() async {
    let arguments = args("-PulseDebugMockServer", Self.first.absoluteString,
                         "-PulseDebugStateOverride", "certificateNotTrusted")
    let store = makeStore(seeded: false, arguments: arguments)
    await run(arguments, store: store, journal: Journal())
    #expect(store.active != nil)
    #expect(store.state == .certificateNotTrusted)
  }

  @Test("The override is dropped with no active server")
  func overrideWithoutServer() async {
    let arguments = args("-PulseResetState", "-PulseDebugStateOverride", "unreachable")
    let store = makeStore(seeded: false, arguments: arguments)
    await run(arguments, store: store, journal: Journal())
    #expect(store.active == nil)
    #expect(store.state == nil)
  }

  @Test("No debug arguments: only start runs")
  func plainLaunch() async {
    let arguments = args()
    let store = makeStore(seeded: false, arguments: arguments)
    let journal = Journal()
    await run(arguments, store: store, journal: journal)
    #expect(journal.events == ["start"])
    #expect(store.active == nil)
  }
}
