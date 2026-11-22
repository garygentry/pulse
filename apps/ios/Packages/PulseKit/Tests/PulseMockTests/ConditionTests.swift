import Foundation
import PulseKit
import Testing
@testable import PulseMock

/// One test per `MockCondition`, asserting what each route answers and what happens to open streams.
@Suite("Mock conditions", .tags(.loopback, .fixtures), .timeLimit(.minutes(1)))
struct ConditionTests {
  typealias S = MockTestSupport

  static let views: [(String, ContractOperation)] = [
    ("/api/overview", .overview), ("/api/alerts", .alerts), ("/api/estate", .estate), ("/api/timeline", .timeline),
  ]
  static let history: [(String, ContractOperation)] = [
    ("/api/history/estate/estate.liveness", .estateHistory),
    ("/api/history/target/host-1/host.cpu.utilization", .targetHistory),
    ("/api/history/alerts", .alertHistory),
    ("/api/history/checks/web", .checkHistory),
  ]

  func decodeSession(_ data: Data) throws -> SessionPayload {
    try JSONDecoder().decode(SessionPayload.self, from: data)
  }

  /// Opens a stream and waits until its full first-connect prelude has arrived.
  func openStreamWithPrelude(_ server: MockServer) async throws -> RawHTTPClient {
    let stream = try await S.openStream(server)
    let playback = try S.playback()
    let prelude = String(decoding: ([playback.retryBlock] + playback.blocks).reduce(Data(), +), as: UTF8.self)
    #expect(await stream.waitForStream { payload, _ in payload == prelude })
    #expect(server.openStreamCount == 1)
    return stream
  }

  /// Asserts the stream ended cleanly: the chunked terminator, then the connection closed.
  func expectEnded(_ stream: RawHTTPClient, _ comment: Comment? = nil) async {
    #expect(await stream.waitForStream { _, terminated in terminated }, comment)
    #expect(await stream.waitForClose(), comment)
    #expect(String(decoding: stream.received, as: UTF8.self).hasSuffix("0\r\n\r\n"), comment)
  }

  @Test(".normal serves typical bodies, ETags and the stream prelude")
  func normal() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let session = try await S.get(server, "/api/session")
    #expect(session.status == 200)
    #expect(session.body == (try S.fixture(.session, .response, "typical")))
    for (target, operation) in Self.views + Self.history {
      let response = try await S.get(server, target)
      #expect(response.status == 200, "\(target)")
      #expect(response.body == (try S.fixture(operation, .response, "typical")), "\(target)")
    }
    #expect(try await S.get(server, "/api/overview").header("ETag") != nil)
    let stream = try await openStreamWithPrelude(server)
    #expect(stream.streamBody().payload.hasPrefix("retry: 10000\n\n"))
    stream.cancel()
    await server.stop()
  }

  @Test(".notReady: overview 200 without ETag/Vary, other views 503 NOT_READY, stream heartbeats only")
  func notReady() async throws {
    let server = try await MockServer.start(condition: .notReady, configuration: S.fast)
    let overview = try await S.get(server, "/api/overview")
    #expect(overview.status == 200)
    #expect(overview.header("ETag") == nil)
    #expect(overview.header("Vary") == nil)
    #expect(overview.header("Cache-Control") == "private, no-cache")
    #expect(overview.body == (try S.fixture(.overview, .response, "typical")))
    for (target, operation) in Self.views.dropFirst() {
      let response = try await S.get(server, target)
      #expect(response.status == 503, "\(target)")
      #expect(response.body == (try S.fixture(operation, .error, "error-not-ready")), "\(target)")
      #expect(response.text.contains("NOT_READY"), "\(target)")
      #expect(response.header("Cache-Control") == "no-store")
    }
    let session = try await S.get(server, "/api/session")
    #expect(session.status == 200)
    for (target, _) in Self.history {
      #expect(try await S.get(server, target).status == 200, "\(target)")
    }
    // A conditional view request still gets the un-tagged 200.
    #expect(try await S.get(server, "/api/overview", headers: ["If-None-Match: *"]).status == 200)

    let stream = try await S.openStream(server)
    server.emitTick()
    #expect(await stream.waitForStream { payload, _ in payload.components(separatedBy: ": heartbeat").count > 4 })
    let payload = stream.streamBody().payload
    #expect(payload.hasPrefix("retry: 10000\n\n: heartbeat\n\n"))
    #expect(!payload.contains("event: tick"))
    stream.cancel()
    await server.stop()
  }

  @Test(".silent: the stream sends headers, then zero body bytes for 1 s", .tags(.realTime))
  func silent() async throws {
    let server = try await MockServer.start(configuration: S.fast)
    try await server.apply(.silent)
    #expect(try await S.get(server, "/api/session").status == 200)
    #expect(try await S.get(server, "/api/overview").status == 200)
    #expect(try await S.get(server, "/api/history/alerts").status == 200)
    let stream = try await S.openStream(server)
    let headLength = try #require(RawHTTPClient.headEnd(stream.received))
    server.emitTick()
    let gotBytes = await stream.wait(timeout: .seconds(1)) { data, closed in data.count > headLength || closed }
    #expect(!gotBytes)
    #expect(stream.received.count == headLength)
    // Leaving .silent resumes heartbeats on the open stream.
    try await server.apply(.normal)
    #expect(await stream.waitForStream { payload, _ in payload.contains(": heartbeat") })
    stream.cancel()
    await server.stop()
  }

  @Test(".unreachable refuses connections, then .normal serves again on the same port")
  func unreachable() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let port = server.port
    let stream = try await S.openStream(server)
    try await server.apply(.unreachable)
    #expect(await stream.waitForClose())
    #expect(server.openStreamCount == 0)
    await #expect(throws: RawHTTPError.self) { _ = try await RawHTTPClient.connect(port: port) }

    try await server.apply(.normal)
    #expect(server.port == port)
    #expect(server.baseURL.absoluteString == "http://127.0.0.1:\(port)")
    let session = try await S.get(server, "/api/session")
    #expect(session.status == 200)
    #expect(server.lastError == nil)
    await server.stop()
  }

  @Test(".unhealthy: views and history 503 bundle-error, session 200, ticks keep flowing")
  func unhealthy() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await openStreamWithPrelude(server)
    try await server.apply(.unhealthy)
    for (target, operation) in Self.views + Self.history {
      let response = try await S.get(server, target)
      #expect(response.status == 503, "\(target)")
      #expect(response.body == (try S.fixture(operation, .error, "bundle-error")), "\(target)")
    }
    let session = try await S.get(server, "/api/session")
    #expect(session.status == 200)
    #expect(session.body == (try S.fixture(.session, .response, "typical")))
    let tick = server.emitTick()
    #expect(await stream.waitForStream { payload, _ in payload.contains("id: \(tick.id)\n") })
    #expect(!stream.streamBody().terminated)
    stream.cancel()
    await server.stop()
  }

  @Test(".incompatible(.serverTooOld) serves a session the app decides is serverTooOld and ends open streams")
  func incompatibleServerTooOld() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await openStreamWithPrelude(server)
    try await server.apply(.incompatible(.serverTooOld))
    await expectEnded(stream)
    let session = try await S.get(server, "/api/session")
    #expect(session.status == 200)
    #expect(Compatibility.decide(client: .current, session: try decodeSession(session.body)) == .serverTooOld)
    #expect(try await S.get(server, "/api/overview").status == 200)
    #expect(try await S.get(server, "/api/history/alerts").status == 200)
    await server.stop()
  }

  @Test(".incompatible(.clientTooOld) serves a session the app decides is clientTooOld and ends open streams")
  func incompatibleClientTooOld() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await openStreamWithPrelude(server)
    try await server.apply(.incompatible(.clientTooOld))
    await expectEnded(stream)
    let session = try await S.get(server, "/api/session")
    #expect(session.status == 200)
    let payload = try decodeSession(session.body)
    #expect(Compatibility.decide(client: .current, session: payload) == .clientTooOld)
    #expect(payload.contract?.major == ContractRequirement.current.major + 1)
    #expect(try await S.get(server, "/api/estate").status == 200)
    await server.stop()
  }

  @Test(".incompatible(.compatible) is exactly .normal")
  func incompatibleCompatible() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await openStreamWithPrelude(server)
    try await server.apply(.incompatible(.compatible))
    let session = try await S.get(server, "/api/session")
    #expect(session.body == (try S.fixture(.session, .response, "typical")))
    let tick = server.emitTick()
    #expect(await stream.waitForStream { payload, _ in payload.contains("id: \(tick.id)\n") })
    #expect(!stream.streamBody().terminated)
    #expect(MockCondition.incompatible(.compatible).name == "normal")
    stream.cancel()
    await server.stop()
  }

  @Test(".displaceStream ends an open stream with 0\\r\\n\\r\\n, then the condition reads .normal")
  func displaceStream() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await openStreamWithPrelude(server)
    try await server.apply(.displaceStream)
    await expectEnded(stream)
    #expect(server.condition == .normal)
    #expect(server.openStreamCount == 0)
    // A reconnect is served as under .normal.
    let again = try await S.openStream(server, headers: ["Last-Event-ID: \(server.currentTick.id)"])
    #expect(await again.waitForStream { payload, _ in payload == "retry: 10000\n\n: heartbeat\n\n" })
    again.cancel()
    await server.stop()
  }

  @Test(".nonPulse answers every route 200 text/html and ends open streams")
  func nonPulse() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await openStreamWithPrelude(server)
    try await server.apply(.nonPulse)
    await expectEnded(stream)
    let targets = ["/api/session", "/api/events", "/api/nope"] + (Self.views + Self.history).map(\.0)
    for target in targets {
      let response = try await S.get(server, target)
      #expect(response.status == 200, "\(target)")
      #expect(response.header("Content-Type") == "text/html; charset=utf-8", "\(target)")
      #expect(response.header("Cache-Control") == "no-store", "\(target)")
      #expect(response.body == MockRouter.nonPulseBody, "\(target)")
    }
    await server.stop()
  }

  @Test("Condition names round-trip and cover every named condition")
  func names() {
    #expect(MockCondition.allNamed.map(\.name) == [
      "normal", "notReady", "silent", "unreachable", "unhealthy",
      "incompatible.serverTooOld", "incompatible.clientTooOld", "displaceStream", "nonPulse",
    ])
    for condition in MockCondition.allNamed { #expect(MockCondition(name: condition.name) == condition) }
    #expect(MockCondition(name: "NotReady") == nil)
    #expect(MockCondition(name: "incompatible.compatible") == nil)
  }
}
