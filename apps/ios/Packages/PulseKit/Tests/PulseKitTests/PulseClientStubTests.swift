import Foundation
import Testing
import PulseTestSupport
@testable import PulseKit

@Suite("PulseClient against a stub URLProtocol", .timeLimit(.minutes(1)))
struct PulseClientStubTests {
  typealias Step = StubURLProtocol.Step

  // MARK: Announcement and request hygiene

  @Test("A session with a credential sends exactly one X-Pulse-Device; without one the request is unchanged")
  func sessionCredential() async throws {
    let step = try StubClient.fixture("fixtures/session/typical.json")
    let stub = StubClient([step, step, step])
    _ = try await stub.client.session()
    _ = try await stub.client.session(credential: nil)
    _ = try await stub.client.session(credential: TestCredential.a)
    #expect(stub.host.requests.count == 3)
    let plain = stub.host.requests[0], none = stub.host.requests[1], device = stub.host.requests[2]
    #expect(none == plain)
    #expect(plain.header("X-Pulse-Device") == nil)
    #expect(device.headers.keys.filter { $0.caseInsensitiveCompare("X-Pulse-Device") == .orderedSame }.count == 1)
    #expect(device.header("X-Pulse-Device") == TestCredential.a.revealForAuthorization())
    #expect(device.header("Authorization") == nil)
    #expect(device.url == plain.url)
    #expect(device.method == plain.method)
    #expect(device.timeoutInterval == plain.timeoutInterval)
    var rest = device.headers
    rest = rest.filter { $0.key.caseInsensitiveCompare("X-Pulse-Device") != .orderedSame }
    #expect(rest == plain.headers)
  }

  @Test("The session request announces ios and the contract requirement exactly once, with an 8 s timeout")
  func sessionAnnouncement() async throws {
    let stub = StubClient([try StubClient.fixture("fixtures/session/typical.json")])
    let payload = try await stub.client.session()
    #expect(payload.contract != nil)

    let request = try #require(stub.host.requests.first)
    #expect(stub.host.requests.count == 1)
    #expect(request.url.path() == "/api/session")
    #expect(request.header("X-Pulse-Client") == "ios")
    #expect(request.header("X-Pulse-Contract") == "1.0")
    #expect(request.headers.keys.filter { $0.lowercased() == "x-pulse-client" }.count == 1)
    #expect(request.headers.keys.filter { $0.lowercased() == "x-pulse-contract" }.count == 1)
    #expect(request.timeoutInterval == 8)
    #expect(request.header("Cookie") == nil)
    #expect(request.header("Authorization") == nil)
    #expect(request.header("If-None-Match") == nil)
  }

  @Test("A custom requirement is announced as major.minMinor")
  func customRequirement() async throws {
    let stub = StubClient([try StubClient.fixture("fixtures/session/typical.json")])
    _ = try await stub.client.session(announcing: ContractRequirement(major: 2, minMinor: 3))
    #expect(stub.host.requests.first?.header("X-Pulse-Contract") == "2.3")
  }

  @Test("Every read operation is callable, builds its path and carries no announcement")
  func everyOperationCallable() async throws {
    let stub = StubClient([
      try StubClient.fixture("fixtures/session/typical.json"),
      try StubClient.fixture("fixtures/overview/typical.json", headers: ["ETag": "\"o1\""]),
      try StubClient.fixture("fixtures/alerts/typical.json"),
      try StubClient.fixture("fixtures/estate/typical.json"),
      try StubClient.fixture("fixtures/timeline/typical.json"),
      try StubClient.fixture("fixtures/history-estate/typical.json"),
      try StubClient.fixture("fixtures/history-target/typical.json"),
      try StubClient.fixture("fixtures/history-alerts/typical.json"),
      try StubClient.fixture("fixtures/history-checks/typical.json"),
      try StubClient.fixture("fixtures/overview/typical.json", headers: ["ETag": "\"o2\""]),
    ], path: "/pulse")
    let c = stub.client

    _ = try await c.session()
    let overview = try await c.overviewResponse()
    _ = try await c.alerts()
    _ = try await c.estate()
    _ = try await c.timeline()
    _ = try await c.estateHistory(.known(.estateLiveness), range: .h24)
    _ = try await c.targetHistory(drilldownID: "web/api", query: .known(.hostCPUUtilization), range: nil)
    _ = try await c.alertHistory(range: .h6)
    _ = try await c.checkHistory(endpoint: "api health", range: .d7)
    let plain = try await c.overview()
    #expect(overview.origin == .network)
    #expect(overview.etag == "\"o1\"")
    #expect(plain == overview.value)

    let urls = stub.host.requests.map { $0.url.absoluteString.replacingOccurrences(of: "https://\(stub.host.name)", with: "") }
    #expect(urls == [
      "/pulse/api/session",
      "/pulse/api/overview",
      "/pulse/api/alerts",
      "/pulse/api/estate",
      "/pulse/api/timeline",
      "/pulse/api/history/estate/estate.liveness?range=24h",
      "/pulse/api/history/target/web%2Fapi/host.cpu.utilization",
      "/pulse/api/history/alerts?range=6h",
      "/pulse/api/history/checks/api%20health?range=7d",
      "/pulse/api/overview",
    ])
    for request in stub.host.requests.dropFirst() {
      #expect(request.header("X-Pulse-Client") == nil)
      #expect(request.header("X-Pulse-Contract") == nil)
      #expect(request.header("Cookie") == nil)
      #expect(request.header("Authorization") == nil)
      #expect(request.timeoutInterval == 15)
    }
    // History requests are never conditional; the second overview is.
    for request in stub.host.requests[5...8] { #expect(request.header("If-None-Match") == nil) }
    #expect(stub.host.requests.last?.header("If-None-Match") == "\"o1\"")

    // The stream factory hands over the events URL below the base path.
    let stream = c.events(lastEventID: "1:2")
    #expect(stream.url.absoluteString == "https://\(stub.host.name)/pulse/api/events")
    #expect(stream.lastEventID == "1:2")
    #expect(stream.transport == .httpsOnly)
    #expect(stub.host.requests.count == 10)
  }

  @Test("A non-Pulse 200 session body is nonPulse; a Pulse body without contract decodes with nil")
  func sessionShape() async throws {
    let stub = StubClient([
      .json(200, Data(#"{"hello":"world"}"#.utf8)),
      .json(200, try ContractFixtures.data("fixtures/handshake/server-too-old-absent.json").sessionMember()),
    ])
    await #expect(throws: PulseError.nonPulse(.notJSON(contentType: "application/json"))) {
      try await stub.client.session()
    }
    let payload = try await stub.client.session()
    #expect(payload.contract == nil)
    #expect(Compatibility.decide(client: .current, session: payload) == .serverTooOld)
  }

  // MARK: Conditional cache

  @Test("Overview sends If-None-Match after an ETag and returns the cached value on 304")
  func conditionalOverview() async throws {
    let stub = StubClient([
      try StubClient.fixture("fixtures/overview/typical.json", headers: ["ETag": "\"a\""]),
      .respond(status: 304, headers: ["ETag": "\"a\""]),
      try StubClient.fixture("fixtures/overview/typical.json"),
      try StubClient.fixture("fixtures/overview/typical.json", headers: ["ETag": "\"b\""]),
      .json(200, Data(#"{"broken":true}"#.utf8), headers: ["ETag": "\"c\""]),
      try StubClient.fixture("fixtures/overview/typical.json"),
    ])
    let c = stub.client
    let first = try await c.overviewResponse()
    let second = try await c.overviewResponse()
    #expect(second.origin == .notModified)
    #expect(second.value == first.value)
    #expect(second.etag == "\"a\"")

    let third = try await c.overviewResponse()        // 200, no ETag
    #expect(third.lacksETag)
    _ = try await c.overviewResponse()                // unconditional; stores "b"
    await #expect {
      _ = try await c.overviewResponse()              // conditional on "b"; fails to decode
    } throws: { error in
      if case .decoding = error as? PulseError { return true }
      return false
    }
    _ = try await c.overviewResponse()                // unconditional again

    let sent = stub.host.requests.map { $0.header("If-None-Match") }
    #expect(sent == [nil, "\"a\"", "\"a\"", nil, "\"b\"", nil])
  }

  // MARK: Transport failures

  @Test("Every TLS trust failure is certificateUntrusted", arguments: [
    URLError.Code.serverCertificateUntrusted, .serverCertificateHasBadDate, .serverCertificateHasUnknownRoot,
    .serverCertificateNotYetValid, .secureConnectionFailed, .clientCertificateRequired,
  ])
  func tlsCodes(code: URLError.Code) async {
    let stub = StubClient([.fail(code)])
    await #expect(throws: PulseError.certificateUntrusted) { try await stub.client.session() }
  }

  @Test("A timed-out request is timeout")
  func timedOut() async {
    let stub = StubClient([.fail(.timedOut)])
    await #expect(throws: PulseError.timeout) { try await stub.client.alerts() }
  }

  @Test("A redirect is refused: nonPulse.redirect and no second request")
  func redirectRefused() async {
    let stub = StubClient([
      .respond(status: 302, headers: ["Location": "https://login.example.com/"]),
      .json(200, Data("{}".utf8)),
    ])
    await #expect(throws: PulseError.nonPulse(.redirect(status: 302))) { try await stub.client.session() }
    #expect(stub.host.requests.count == 1)
  }

  @Test("An http base under HTTPS-only is noRoute and never reaches the network")
  func httpRefused() async {
    let stub = StubClient([.json(200, Data("{}".utf8))], scheme: "http")
    await #expect(throws: PulseError.unreachable(.noRoute)) { try await stub.client.session() }
    await #expect(throws: PulseError.unreachable(.noRoute)) { try await stub.client.overview() }
    #expect(stub.host.requests.isEmpty)
  }

  // MARK: Cancellation

  @Test("Cancelling the calling task while the request hangs throws cancelled")
  func cancelWhileHanging() async {
    let stub = StubClient([.hang])
    let host = stub.host
    let task = Task { try await stub.client.alerts() }
    #expect(await eventually { host.requests.count == 1 })
    task.cancel()
    await #expect(throws: PulseError.cancelled) { try await task.value }
  }

  @Test("A response arriving after cancellation is dropped and leaves the cache unchanged")
  func lateResponseDropped() async throws {
    let channel = StubChannel()
    let stub = StubClient([
      try StubClient.fixture("fixtures/overview/typical.json", headers: ["ETag": "\"a\""]),
      .controlled(channel),
      .respond(status: 304),
    ])
    let c = stub.client
    let first = try await c.overviewResponse()
    let task = Task { try await c.overviewResponse() }
    #expect(await eventually { channel.isAttached })
    task.cancel()
    channel.sendHeaders(status: 200, headers: ["Content-Type": "application/json", "ETag": "\"late\""])
    channel.send(try ContractFixtures.data("fixtures/overview/typical.json"))
    channel.finish()
    await #expect(throws: PulseError.cancelled) { try await task.value }

    let third = try await c.overviewResponse()
    #expect(third.origin == .notModified)
    #expect(third.value == first.value)
    #expect(stub.host.requests.map { $0.header("If-None-Match") } == [nil, "\"a\"", "\"a\""])
  }

  @Test("After invalidate every call throws cancelled without a request")
  func invalidated() async {
    let stub = StubClient([.json(200, Data("{}".utf8))])
    await stub.client.invalidate()
    await stub.client.invalidate()   // idempotent
    await #expect(throws: PulseError.cancelled) { try await stub.client.session() }
    await #expect(throws: PulseError.cancelled) { try await stub.client.overview() }
    await #expect(throws: PulseError.cancelled) { try await stub.client.checkHistory(endpoint: "x", range: nil) }
    #expect(stub.host.requests.isEmpty)
  }

  @Test("An already-cancelled task throws cancelled without a request")
  func preCancelled() async {
    let stub = StubClient([.json(200, Data("{}".utf8))])
    let client = stub.client
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return try await client.session()
    }
    await #expect(throws: PulseError.cancelled) { try await task.value }
    #expect(stub.host.requests.isEmpty)
  }

  // MARK: Errors per operation

  @Test("Server errors are classified per operation", arguments: [
    ("fixtures/alerts/error-not-ready.json", 503),
    ("fixtures/errors/bundle-error-missing.json", 503),
    ("fixtures/errors/internal-error.json", 500),
  ])
  func serverErrors(fixture: String, status: Int) async throws {
    let stub = StubClient([.json(status, try ContractFixtures.data(fixture))])
    do {
      _ = try await stub.client.alerts()
      Issue.record("expected an error")
    } catch {
      switch (fixture, error) {
      case ("fixtures/alerts/error-not-ready.json", .notReady): break
      case ("fixtures/errors/bundle-error-missing.json", .bundle): break
      case ("fixtures/errors/internal-error.json", .server(500, .known(.internalError), _, _, _)): break
      default: Issue.record("unexpected \(error) for \(fixture)")
      }
    }
  }

  @Test("ViewResponse reports a missing ETag")
  func viewResponse() {
    let a = ViewResponse(value: 1, etag: nil, origin: .network)
    #expect(a.lacksETag)
    #expect(a == ViewResponse(value: 1, etag: nil, origin: .network))
    #expect(!ViewResponse(value: 1, etag: "\"x\"", origin: .notModified).lacksETag)
  }

  @Test("The client-owned configuration is the client session configuration")
  func configuration() {
    let c = PulseClient.makeConfiguration()
    #expect(c.urlCache == nil)
    #expect(c.httpCookieStorage == nil)
    #expect(c.urlCredentialStorage == nil)
    #expect(c.timeoutIntervalForRequest == 15)
  }
}

private extension Data {
  /// The `session` member of a handshake fixture, re-serialised.
  func sessionMember() throws -> Data {
    let object = try JSONSerialization.jsonObject(with: self) as? [String: Any]
    return try JSONSerialization.data(withJSONObject: object?["session"] ?? [:])
  }
}
