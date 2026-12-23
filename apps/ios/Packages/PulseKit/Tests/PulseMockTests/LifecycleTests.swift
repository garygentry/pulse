import Foundation
import PulseKit
import Testing
@testable import PulseMock

@Suite("Mock server lifecycle", .tags(.loopback), .timeLimit(.minutes(1)))
struct LifecycleTests {
  typealias S = MockTestSupport

  @Test("start binds 127.0.0.1 on an OS-chosen port; baseURL has no trailing slash")
  func startsOnLoopback() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    #expect(server.port != 0)
    #expect(server.baseURL.absoluteString == "http://127.0.0.1:\(server.port)")
    #expect(server.condition == .normal)
    #expect(try await S.get(server, "/api/session").status == 200)
    await server.stop()
  }

  @Test("stop() twice is safe and refuses new connections")
  func stopTwice() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let port = server.port
    let stream = try await S.openStream(server)
    await server.stop()
    await server.stop()
    #expect(await stream.waitForClose())
    #expect(server.openStreamCount == 0)
    await #expect(throws: RawHTTPError.self) { _ = try await RawHTTPClient.connect(port: port) }
  }

  @Test("apply after stop throws .stopped")
  func applyAfterStop() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    await server.stop()
    await #expect(throws: MockServerError.stopped) { try await server.apply(.normal) }
    await #expect(throws: MockServerError.stopped) { try await server.apply(.unreachable) }
  }

  @Test("start(port:) on a port held by another listener throws bindFailed")
  func portInUse() async throws {
    let holder = try await MockServer.start(configuration: S.quiet)
    let port = holder.port
    await #expect {
      _ = try await MockServer.start(port: port, configuration: S.quiet)
    } throws: { error in
      guard case MockServerError.bindFailed(let failedPort, _) = error else { return false }
      return failedPort == port
    }
    // The holder is unaffected.
    #expect(try await S.get(holder, "/api/session").status == 200)
    await holder.stop()
  }

  @Test("A catalog lacking stream-typical throws .fixtures(.noEntry) before binding")
  func missingTranscript() async throws {
    let contract = try S.contractCopy { $0.scenario == "stream-typical" }
    defer { try? FileManager.default.removeItem(at: contract) }
    // A port that is in use proves the fixtures are checked first: binding it would throw bindFailed.
    let holder = try await MockServer.start(configuration: S.quiet)
    await #expect(throws: MockServerError.fixtures(.noEntry(
      operation: "SSE /api/events", kind: "stream", scenario: "stream-typical"))) {
      _ = try await MockServer.start(contractRoot: contract, port: holder.port, configuration: S.quiet)
    }
    await holder.stop()
  }

  @Test("A contract directory without index.json throws .fixtures(.indexMissing)")
  func missingIndex() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "pulse-mock-empty-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }
    await #expect {
      _ = try await MockServer.start(contractRoot: dir, configuration: S.quiet)
    } throws: { error in
      guard case MockServerError.fixtures(.indexMissing) = error else { return false }
      return true
    }
  }

  @Test("Starting in .unreachable fixes the port; .normal later serves on it")
  func startUnreachable() async throws {
    let server = try await MockServer.start(condition: .unreachable, configuration: S.quiet)
    let port = server.port
    #expect(port != 0)
    await #expect(throws: RawHTTPError.self) { _ = try await RawHTTPClient.connect(port: port) }
    try await server.apply(.normal)
    #expect(server.port == port)
    #expect(try await S.get(server, "/api/session").status == 200)
    await server.stop()
  }

  @Test("The condition setter applies its effects shortly after")
  func conditionSetter() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await S.openStream(server)
    server.condition = .displaceStream
    #expect(await stream.waitForClose())
    // The one-shot resets the condition before it ends the streams.
    #expect(server.condition == .normal)
    await server.stop()
  }

  @Test("Requests are recorded with lower-cased headers, operation and status, oldest first; clearRequests empties")
  func requestLog() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    _ = try await S.get(server, "/api/session", headers: ["X-Pulse-Client: ios", "X-Pulse-Client: other"])
    _ = try await S.get(server, "/api/history/checks/a%2Fb?range=24h")
    _ = try await S.get(server, "/api/nope")
    _ = try await S.get(server, "/api/history/alerts?range=2h")
    let stream = try await S.openStream(server)
    let records = server.requests
    #expect(records.map(\.target) == [
      "/api/session", "/api/history/checks/a%2Fb?range=24h", "/api/nope", "/api/history/alerts?range=2h", "/api/events",
    ])
    #expect(records.map(\.operation) == [.session, .checkHistory, nil, .alertHistory, .events])
    #expect(records.map(\.status) == [200, 200, 404, 400, 200])
    #expect(records[0].headers["x-pulse-client"] == "ios")
    #expect(records[0].method == "GET")
    #expect(zip(records, records.dropFirst()).allSatisfy { $0.receivedAt <= $1.receivedAt })
    let viaProtocol = try await (server as any MockControlling).recordedRequests()
    #expect(viaProtocol == records)
    server.clearRequests()
    #expect(server.requests.isEmpty)
    stream.cancel()
    await server.stop()
  }

  @Test("The request log keeps only the newest requestLogLimit entries")
  func requestLogLimit() async throws {
    let server = try await MockServer.start(configuration: .init(heartbeatInterval: .seconds(3600), requestLogLimit: 2))
    for target in ["/api/overview", "/api/alerts", "/api/estate"] { _ = try await S.get(server, target) }
    #expect(server.requests.map(\.target) == ["/api/alerts", "/api/estate"])
    await server.stop()
  }

  @Test("Pipelined requests on one keep-alive connection are answered in order")
  func pipelining() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let client = try await RawHTTPClient.connect(port: server.port)
    client.send("GET /api/session HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\nGET /api/nope HTTP/1.1\r\nHost: 127.0.0.1\r\n\r\n")
    let session = try S.fixture(.session, .response, "typical")
    let notFound = try S.fixture(.anyAPI, .error, "api-not-found")
    #expect(await client.wait { data, _ in
      let text = String(decoding: data, as: UTF8.self)
      return text.components(separatedBy: "HTTP/1.1 ").count == 3 && data.count > session.count + notFound.count
    })
    let text = String(decoding: client.received, as: UTF8.self)
    let first = try #require(text.range(of: "HTTP/1.1 200 OK"))
    let second = try #require(text.range(of: "HTTP/1.1 404 Not Found"))
    #expect(first.lowerBound < second.lowerBound)
    #expect(text.contains("Connection: keep-alive"))
    #expect(!client.isClosed)
    client.cancel()
    await server.stop()
  }

  @Test("A malformed or oversized request is answered 400 / 431 and the connection closes")
  func parseErrorsOverTheWire() async throws {
    let server = try await MockServer.start(configuration: .init(heartbeatInterval: .seconds(3600), maxHeaderBytes: 1_024))
    let bad = try await RawHTTPClient.connect(port: server.port)
    bad.send("GET / HTTP/2.0\r\n\r\n")
    #expect(try await bad.readResponse().status == 400)
    #expect(await bad.waitForClose())
    let large = try await RawHTTPClient.connect(port: server.port)
    large.send("GET / HTTP/1.1\r\nX-Filler: " + String(repeating: "a", count: 2_000))
    #expect(try await large.readResponse().status == 431)
    #expect(await large.waitForClose())
    let body = try await RawHTTPClient.connect(port: server.port)
    body.send("GET /api/session HTTP/1.1\r\nTransfer-Encoding: chunked\r\n\r\n")
    #expect(try await body.readResponse().status == 400)
    #expect(await body.waitForClose())
    await server.stop()
  }

  @Test("MockServer drives through MockControlling")
  func mockControlling() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let control: any MockControlling = server
    #expect(control.baseURL == server.baseURL)
    let tick = try await control.emitTick(changing: [.alerts])
    #expect(server.currentTick == tick)
    try await control.apply(.notReady)
    #expect(server.condition == .notReady)
    #expect(try await S.get(server, "/api/alerts").status == 503)
    await server.stop()
  }

  /// One `POST /api/mutations/acks` with a device header and `key`, over a fresh connection.
  static func ack(_ server: MockServer, key: String, fingerprint: String = "0000000000000001") async throws
    -> RawHTTPClient.Response
  {
    let body = #"{"fingerprint":"\#(fingerprint)"}"#
    let text = [
      "POST /api/mutations/acks HTTP/1.1", "Host: 127.0.0.1", "X-Pulse-Device: \(String(repeating: "A", count: 43))",
      "Content-Type: application/json", "Idempotency-Key: \(key)", "Content-Length: \(body.utf8.count)",
      "Connection: close",
    ].joined(separator: "\r\n") + "\r\n\r\n" + body
    let client = try await RawHTTPClient.connect(port: server.port)
    defer { client.cancel() }
    client.send(text)
    return try await client.readResponse()
  }

  @Test("The write setters drive the mutation routes through MockControlling; recordedWrites skips replays")
  func writeSetters() async throws {
    let server = try await MockServer.start(configuration: .init(heartbeatInterval: .seconds(3600), pushCapability: true))
    let control: any MockControlling = server
    #expect(try await Self.ack(server, key: "key-00000001").status == 404)
    try await control.setWrites(.available)
    let start = ContinuousClock.now
    #expect(try await Self.ack(server, key: "key-00000001").status == 200)
    let replayed = try await Self.ack(server, key: "key-00000001")
    #expect(replayed.status == 200)
    #expect(replayed.header("Idempotency-Replayed") == "true")
    #expect(try await Self.ack(server, key: "key-00000002", fingerprint: "0000000000000002").status == 200)
    let writes = try await control.recordedWrites()
    #expect(writes.map(\.operation) == [.acknowledge, .acknowledge])
    #expect(writes.map(\.target) == ["0000000000000001", "0000000000000002"])
    #expect(writes.map(\.keyHash) == [MockWriteRecord.keyHash("key-00000001"), MockWriteRecord.keyHash("key-00000002")])
    #expect(writes[0].keyHash.count == 16)
    #expect(MockWriteRecord.keyHash("") == "cbf29ce484222325")
    #expect(writes.allSatisfy { $0.receivedAt >= start })
    #expect(writes[0].receivedAt <= writes[1].receivedAt)

    try await control.setWriteDenial(.refused(.writePathDegraded))
    #expect(try await Self.ack(server, key: "key-00000003").status == 503)
    try await control.setWriteDenial(.proxy)
    #expect(try await Self.ack(server, key: "key-00000003").status == 401)
    try await control.setWriteDenial(nil)
    try await control.setWriteLatency(.milliseconds(300))
    let delayed = ContinuousClock.now
    #expect(try await Self.ack(server, key: "key-00000003").status == 200)
    #expect(ContinuousClock.now - delayed >= .milliseconds(300))
    try await control.setWriteLatency(.zero)
    // Refusals are not applied writes.
    #expect(try await control.recordedWrites().count == 3)
    #expect(try await control.followedFingerprints() == [])
    await server.stop()
  }

  @Test("Every write setter and reader throws .stopped after stop()")
  func writeSettersAfterStop() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let control: any MockControlling = server
    await server.stop()
    await #expect(throws: MockServerError.stopped) { try await control.setWrites(.available) }
    await #expect(throws: MockServerError.stopped) { try await control.setWriteDenial(.proxy) }
    await #expect(throws: MockServerError.stopped) { try await control.setWriteDenial(nil) }
    await #expect(throws: MockServerError.stopped) { try await control.setWriteLatency(.seconds(1)) }
    await #expect(throws: MockServerError.stopped) { _ = try await control.recordedWrites() }
    await #expect(throws: MockServerError.stopped) { _ = try await control.followedFingerprints() }
  }

  @Test("A server released without stop() is deallocated (no retain cycle keeps its listener alive)")
  func releasedWithoutStop() async throws {
    var server: MockServer? = try await MockServer.start(configuration: S.quiet)
    _ = try await S.get(try #require(server), "/api/session")
    weak let weakServer = server
    server = nil
    // A callback running on the server's queue may hold it for a moment longer. A retain cycle never lets go.
    let deadline = ContinuousClock.now + .seconds(5)
    while weakServer != nil, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
    #expect(weakServer == nil)
  }

  @Test("MockServerError descriptions name the fix")
  func errorDescriptions() {
    #expect(MockServerError.stopped.description == "PulseMock was stopped.")
    #expect(MockServerError.bindFailed(port: nil, reason: "x").description
      == "PulseMock could not listen on 127.0.0.1 (OS-chosen port): x.")
    #expect(MockServerError.bindFailed(port: 8787, reason: "x").description.hasSuffix(
      "Is another process using the port? Pass --port 0 to let the OS choose."))
    #expect(MockServerError.rebindFailed(port: 8787, reason: "x").description
      == "PulseMock could not restart on 127.0.0.1:8787 after .unreachable: x.")
  }
}
