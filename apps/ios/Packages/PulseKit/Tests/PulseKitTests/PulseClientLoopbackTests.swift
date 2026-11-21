import Foundation
import PulseMock
import Testing
@testable import PulseKit

/// Shared setup for suites that talk to a real `MockServer` over loopback.
enum Loopback {
  /// Heartbeats far enough apart that none arrives during a test.
  static let quiet = MockServer.Configuration(heartbeatInterval: .seconds(3600))

  /// `.debug` admitting exactly the mock's `127.0.0.1:<port>`.
  static func transport(for mock: MockServer) -> TransportPolicy {
    .debug(DebugTransportAllowance(loopbackEndpoints: [.init(host: "127.0.0.1", port: Int(mock.port))]))
  }

  /// A client for `mock` on a real URLSession built from `PulseClient.makeConfiguration()`.
  static func client(for mock: MockServer) -> PulseClient {
    PulseClient(baseURL: mock.baseURL, transport: transport(for: mock))
  }

  /// The `typical` response fixture of `operation`, decoded as `T`.
  static func typical<T: Decodable>(_ operation: ContractOperation, as _: T.Type, from mock: MockServer) throws -> T {
    let entry = try mock.catalog.entry(operation: operation.rawValue, kind: .response, scenario: "typical")
    return try JSONDecoder().decode(T.self, from: mock.catalog.data(for: entry))
  }

  /// The `PulseError` `body` throws, or `nil` when it returns (or throws something else).
  static func error(from body: () async throws -> Void) async -> PulseError? {
    do {
      try await body()
      return nil
    } catch {
      return error as? PulseError
    }
  }

  /// Requests the mock recorded for `operation`, oldest first.
  static func requests(_ mock: MockServer, for operation: ContractOperation) -> [MockRequestRecord] {
    mock.requests.filter { $0.operation == operation }
  }
}

/// `PulseClient` against `PulseMock` over loopback: the real URLSession path, classification of what a real socket
/// delivers, and the conditional-request round trip.
@Suite("PulseClient (loopback)", .tags(.loopback, .fixtures), .timeLimit(.minutes(1)))
struct PulseClientLoopbackTests {
  typealias L = Loopback

  @Test("Every read operation decodes its typical fixture over loopback")
  func everyOperation() async throws {
    let mock = try await MockServer.start(configuration: L.quiet)
    let client = L.client(for: mock)

    #expect(try await client.session() == L.typical(.session, as: SessionPayload.self, from: mock))
    #expect(try await client.overview() == L.typical(.overview, as: OverviewSnapshotV2.self, from: mock))
    #expect(try await client.alerts() == L.typical(.alerts, as: AlertsPayload.self, from: mock))
    #expect(try await client.estate() == L.typical(.estate, as: EstatePayload.self, from: mock))
    #expect(try await client.timeline() == L.typical(.timeline, as: TimelinePayload.self, from: mock))
    #expect(try await client.estateHistory(.known(.estateLiveness), range: .h24)
            == L.typical(.estateHistory, as: HistoryPayload.self, from: mock))
    #expect(try await client.targetHistory(drilldownID: "host-1", query: .known(.hostCPUUtilization), range: nil)
            == L.typical(.targetHistory, as: HistoryPayload.self, from: mock))
    #expect(try await client.alertHistory(range: .h6)
            == L.typical(.alertHistory, as: IntervalHistoryPayload.self, from: mock))
    #expect(try await client.checkHistory(endpoint: "web/api", range: nil)
            == L.typical(.checkHistory, as: EndpointHistoryPayload.self, from: mock))

    // The mock routed every request to the operation the client meant, and answered each with 200.
    let seen = mock.requests
    #expect(seen.map(\.operation) == [.session, .overview, .alerts, .estate, .timeline,
                                      .estateHistory, .targetHistory, .alertHistory, .checkHistory])
    #expect(seen.allSatisfy { $0.status == 200 })
    #expect(seen.first { $0.operation == .checkHistory }?.target == "/api/history/checks/web%2Fapi")

    // Only the session request announces the client, exactly once each.
    let session = try #require(seen.first)
    #expect(session.headers["x-pulse-client"] == ClientAnnouncement.clientName)
    #expect(session.headers["x-pulse-contract"] == "1.0")
    #expect(seen.dropFirst().allSatisfy { $0.headers["x-pulse-client"] == nil && $0.headers["x-pulse-contract"] == nil })
    #expect(seen.allSatisfy { $0.headers["cookie"] == nil && $0.headers["authorization"] == nil })
    await client.invalidate()
    await mock.stop()
  }

  @Test("Overview twice: the second request is conditional and answered 304")
  func conditionalOverview() async throws {
    let mock = try await MockServer.start(configuration: L.quiet)
    let client = L.client(for: mock)

    let first = try await client.overviewResponse()
    #expect(first.origin == .network)
    let etag = try #require(first.etag)
    let second = try await client.overviewResponse()
    #expect(second.origin == .notModified)
    #expect(second.etag == etag)
    #expect(second.value == first.value)

    let overviews = L.requests(mock, for: .overview)
    try #require(overviews.count == 2)
    #expect(overviews[0].headers["if-none-match"] == nil)
    #expect(overviews[1].headers["if-none-match"] == etag)
    #expect(overviews.map(\.status) == [200, 304])

    // A new overview identity changes the ETag: the next conditional request gets a full 200.
    mock.emitTick(changing: [.overview])
    let third = try await client.overviewResponse()
    #expect(third.origin == .network)
    #expect(third.etag != etag)
    #expect(L.requests(mock, for: .overview).last?.status == 200)

    // History is never conditional.
    _ = try await client.alertHistory(range: nil)
    _ = try await client.alertHistory(range: nil)
    #expect(L.requests(mock, for: .alertHistory).allSatisfy { $0.headers["if-none-match"] == nil && $0.status == 200 })
    await client.invalidate()
    await mock.stop()
  }

  @Test(".notReady: alerts is notReady, overview lacks an ETag and is not cached")
  func notReady() async throws {
    let mock = try await MockServer.start(condition: .notReady, configuration: L.quiet)
    let client = L.client(for: mock)
    await #expect(throws: PulseError.notReady) { try await client.alerts() }
    let overview = try await client.overviewResponse()
    #expect(overview.lacksETag)
    _ = try await client.overviewResponse()
    #expect(L.requests(mock, for: .overview).allSatisfy { $0.headers["if-none-match"] == nil })
    await client.invalidate()
    await mock.stop()
  }

  @Test(".unhealthy: views and history are a bundle error; the session still answers")
  func unhealthy() async throws {
    let mock = try await MockServer.start(condition: .unhealthy, configuration: L.quiet)
    let client = L.client(for: mock)
    _ = try await client.session()
    for call in [
      { () async throws in _ = try await client.overview() },
      { () async throws in _ = try await client.estate() },
      { () async throws in _ = try await client.alertHistory(range: nil) },
    ] {
      let error = await L.error(from: call)
      guard case .bundle(let kind, let message)? = error else { Issue.record("got \(String(describing: error))"); continue }
      #expect(kind == .known(.missing))
      #expect(!message.isEmpty)
    }
    await client.invalidate()
    await mock.stop()
  }

  @Test(".nonPulse: every operation is nonPulse(notJSON) with the HTML content type")
  func nonPulse() async throws {
    let mock = try await MockServer.start(condition: .nonPulse, configuration: L.quiet)
    let client = L.client(for: mock)
    for call in [
      { () async throws in _ = try await client.session() },
      { () async throws in _ = try await client.overview() },
      { () async throws in _ = try await client.checkHistory(endpoint: "web", range: nil) },
    ] {
      let error = await L.error(from: call)
      guard case .nonPulse(.notJSON(let contentType))? = error else {
        Issue.record("got \(String(describing: error))"); continue
      }
      #expect(Classifier.mediaType(of: contentType) == "text/html")
    }
    await client.invalidate()
    await mock.stop()
  }

  @Test(".unreachable: a refused connection is unreachable(.refused); recovery serves again on the same port")
  func unreachable() async throws {
    let mock = try await MockServer.start(configuration: L.quiet)
    let client = L.client(for: mock)
    let port = mock.port
    try await mock.apply(.unreachable)
    await #expect(throws: PulseError.unreachable(.refused)) { try await client.session() }
    await #expect(throws: PulseError.unreachable(.refused)) { try await client.overview() }
    try await mock.apply(.normal)
    #expect(mock.port == port)
    _ = try await client.session()
    await client.invalidate()
    await mock.stop()
  }

  @Test("Incompatible sessions decide the matching outcome", arguments: [Compatibility.serverTooOld, .clientTooOld])
  func incompatible(side: Compatibility) async throws {
    let mock = try await MockServer.start(condition: .incompatible(side), configuration: L.quiet)
    let client = L.client(for: mock)
    let session = try await client.session()
    #expect(Compatibility.decide(client: .current, session: session) == side)
    await client.invalidate()
    await mock.stop()
  }
}
