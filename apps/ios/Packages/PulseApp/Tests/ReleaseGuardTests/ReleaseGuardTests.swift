import ConnectionStore
import DebugSupport
import Foundation
import Glance
import Onboarding
import PulseKit
import PulseTestSupport
import Synchronization
import Testing

/// One input and the refusal it must get.
struct RefusalRow: Sendable, CustomTestStringConvertible {
  let input: String
  let refusal: BaseRefusal
  init(_ input: String, _ refusal: BaseRefusal) {
    self.input = input
    self.refusal = refusal
  }
  var testDescription: String { "\(input) → \(refusal)" }
}

/// A probe that only counts its calls, so a refusal can be shown to happen before any handshake.
final class CountingProbe: ServerProbe {
  private let calls = Mutex(0)
  var count: Int { calls.withLock { $0 } }
  func session(at baseURL: URL) async throws(PulseError) -> SessionPayload {
    calls.withLock { $0 += 1 }
    throw .timeout
  }
}

/// Release-configuration proof that no debug-only path is reachable: run by the ReleaseGuards plan with
/// `-configuration Release`. Public API only, so it tests what the shipped modules expose.
@MainActor
@Suite("Release guards", .timeLimit(.minutes(1)))
struct ReleaseGuardTests {
  /// The bare-address inputs every Release entry path must refuse, with the refusal each one gets.
  nonisolated static let manualEntryRows: [RefusalRow] = [
    RefusalRow("http://127.0.0.1", .notHTTPS),
    RefusalRow("http://127.0.0.1:8787", .notHTTPS),
    RefusalRow("https://localhost", .loopback),
    RefusalRow("127.0.0.1:8787", .loopback),
    RefusalRow("http://pulse.example.com", .notHTTPS),
  ]

  /// The http and loopback addresses that are valid URLs, fed to the add pipeline as `.base(url)`.
  nonisolated static let pipelineRows: [RefusalRow] = [
    RefusalRow("http://127.0.0.1", .notHTTPS),
    RefusalRow("https://localhost", .loopback),
    RefusalRow("http://pulse.example.com", .notHTTPS),
  ]

  @Test("The plan runs this target in the Release configuration")
  func runsInRelease() {
    #if DEBUG
    Issue.record("ReleaseGuardTests must run in the Release configuration (ReleaseGuards plan)")
    #endif
  }

  @Test("Release builds have no debug mechanism")
  func debugSupportUnavailable() {
    #expect(DebugSupport.isAvailable == false)
  }

  @Test("Release builds have no Glance debug mechanism")
  func glanceDebugUnavailable() {
    #expect(GlanceDebug.isAvailable == false)
  }

  @Test("Manual entry refuses http and loopback addresses", arguments: manualEntryRows)
  func manualEntryRefuses(_ row: RefusalRow) {
    #expect(AddressNormaliser.normaliseManualEntry(row.input) == .refused(row.refusal))
  }

  @Test("Connect links refuse http and loopback addresses")
  func connectLinkRefuses() {
    #expect(ConnectLink.parse("pulse://connect?v=1&url=http%3A%2F%2F127.0.0.1%3A8787") == .failure(.notHTTPS))
    #expect(ConnectLink.parse("pulse://connect?v=1&url=https%3A%2F%2Flocalhost") == .failure(.malformedURL))
  }

  @Test("The client refuses plain HTTP before any request is made")
  func clientRefusesHTTP() async throws {
    let recorder = StubURLProtocol.register(host: "127.0.0.1", [.json(200, Data("{}".utf8))])
    defer { StubURLProtocol.unregister(recorder) }
    let url = try #require(URL(string: "http://127.0.0.1:8787"))
    let client = PulseClient(baseURL: url, transport: .httpsOnly, session: StubURLProtocol.makeSession())

    var thrown: PulseError?
    do {
      _ = try await client.session(announcing: .current)
    } catch {
      thrown = error
    }
    #expect(thrown != nil, "session(announcing:) succeeded over plain HTTP")
    #expect(recorder.requests.isEmpty, "a request reached the network layer: \(recorder.requests)")
  }

  @Test("The add pipeline refuses http and loopback addresses and saves nothing", arguments: pipelineRows)
  func pipelineRefuses(_ row: RefusalRow) async throws {
    let store = ConnectionStore(transport: .httpsOnly)
    let probe = CountingProbe()
    let pipeline = AddServerPipeline(store: store, probe: probe)
    let url = try #require(URL(string: row.input))

    let result = await pipeline.add(.base(url))

    #expect(result == .refused(row.refusal))
    #expect(probe.count == 0, "the pipeline probed a refused address")
    #expect(store.servers.isEmpty)
  }
}
