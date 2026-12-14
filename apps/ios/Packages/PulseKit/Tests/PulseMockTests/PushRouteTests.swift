import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import PulseMock

@Suite("Push routes", .tags(.loopback, .fixtures))
struct PushRouteTests {
  typealias S = MockTestSupport

  // MARK: - Helpers

  /// A placeholder device credential: 43 base64url characters.
  static let credential = String(repeating: "A", count: 43)
  static let bearer = "Authorization: Bearer \(credential)"
  /// A placeholder pairing token.
  static let pairToken = String(repeating: "A", count: 22)
  static let redeemBody = #"{"displayName":"iPhone","token":"\#(pairToken)"}"#
  static let putBody =
    #"{"apnsToken":"\#(String(repeating: "0", count: 64))","environment":"sandbox","#
    + #""preferences":{"critical":true,"info":false,"warning":true}}"#

  static func start(_ configuration: MockServer.Configuration = .init(pushCapability: true)) async throws -> MockServer {
    var configuration = configuration
    configuration.heartbeatInterval = .seconds(3600)
    return try await MockServer.start(configuration: configuration)
  }

  /// The request text for one push call (`Content-Length` added for a body).
  static func requestText(
    _ method: String, _ target: String, headers: [String] = [], body: String? = nil, close: Bool = true
  ) -> String {
    var lines = ["\(method) \(target) HTTP/1.1", "Host: 127.0.0.1"] + headers
    if let body { lines.append("Content-Length: \(body.utf8.count)") }
    if close { lines.append("Connection: close") }
    return lines.joined(separator: "\r\n") + "\r\n\r\n" + (body ?? "")
  }

  /// One call over a fresh loopback connection.
  static func call(
    _ server: MockServer, _ method: String, _ target: String, headers: [String] = [], body: String? = nil
  ) async throws -> RawHTTPClient.Response {
    let client = try await RawHTTPClient.connect(port: server.port)
    defer { client.cancel() }
    client.send(requestText(method, target, headers: headers, body: body))
    return try await client.readResponse()
  }

  /// The well-formed call for an operation.
  static func call(_ server: MockServer, _ operation: MockOperation) async throws -> RawHTTPClient.Response {
    switch operation {
    case .pairingRedeem:
      try await call(server, "POST", "/api/push/pairings/redeem",
                     headers: ["Content-Type: application/json"], body: redeemBody)
    case .deviceRegister:
      try await call(server, "PUT", "/api/push/device",
                     headers: [bearer, "Content-Type: application/json; charset=utf-8"], body: putBody)
    default:
      try await call(server, "DELETE", "/api/push/device", headers: [bearer])
    }
  }

  static func object(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  static func fixture(_ operation: ContractOperation, _ kind: FixtureKind, _ scenario: String) throws -> Data {
    try S.fixture(operation, kind, scenario)
  }

  static func expectPushHeaders(_ response: RawHTTPClient.Response) {
    #expect(response.header("Cache-Control") == "private, no-store")
    if response.status == 204 {
      #expect(response.header("Content-Type") == nil)
      #expect(response.header("Content-Length") == nil)
      #expect(response.body.isEmpty)
    } else {
      #expect(response.header("Content-Type") == "application/json; charset=utf-8")
    }
  }

  /// The sent preferences and environment came back.
  static func expectEcho(_ data: Data, environment: String? = "sandbox") throws {
    let object = try object(data)
    let preferences = try #require(object["preferences"] as? [String: Bool])
    #expect(preferences == ["critical": true, "info": false, "warning": true])
    if let environment { #expect(object["environment"] as? String == environment) }
    #expect(object["deviceId"] as? String != nil)
  }

  // MARK: - Defaults

  @Test("Defaults: redeem 201, PUT 200 echoing the request, DELETE 204 with no body", arguments: MockOperation.push)
  func defaults(_ operation: MockOperation) async throws {
    let server = try await Self.start()
    let response = try await Self.call(server, operation)
    Self.expectPushHeaders(response)
    switch operation {
    case .pairingRedeem:
      #expect(response.status == 201)
      #expect(response.body == (try Self.fixture(.pairingRedeem, .response, "redeemed")))
    case .deviceRegister:
      #expect(response.status == 200)
      try Self.expectEcho(response.body)
    default:
      #expect(response.status == 204)
      #expect(response.body.isEmpty)
    }
    await server.stop()
  }

  // MARK: - Scenarios

  enum Expected: Sendable, Equatable {
    case index(ContractOperation, FixtureKind, String)
    case methodNotAllowed
    case internalError
    case empty
    case echo(environment: String)
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let operation: MockOperation
    let scenario: String
    let status: Int
    let expected: Expected
    var testDescription: String { "\(operation)=\(scenario)" }
  }

  /// Every selectable push scenario except `timeout` (covered by `timeoutHolds`).
  static let scenarioRows: [Row] = [
    Row(operation: .pairingRedeem, scenario: "redeemed", status: 201,
        expected: .index(.pairingRedeem, .response, "redeemed")),
    Row(operation: .pairingRedeem, scenario: "pairing-refused", status: 403,
        expected: .index(.pairingRedeem, .error, "pairing-refused")),
    Row(operation: .pairingRedeem, scenario: "device-cap-reached", status: 409,
        expected: .index(.pairingRedeem, .error, "device-cap-reached")),
    Row(operation: .pairingRedeem, scenario: "rate-limited", status: 429,
        expected: .index(.pairingRedeem, .error, "rate-limited")),
    Row(operation: .pairingRedeem, scenario: "push-unavailable", status: 503,
        expected: .index(.pairingRedeem, .error, "push-unavailable")),
    Row(operation: .pairingRedeem, scenario: "invalid-request", status: 400,
        expected: .index(.pairingRedeem, .error, "invalid-request")),
    Row(operation: .pairingRedeem, scenario: "payload-too-large", status: 413,
        expected: .index(.pairingRedeem, .error, "payload-too-large")),
    Row(operation: .pairingRedeem, scenario: "push-not-configured", status: 405, expected: .methodNotAllowed),
    Row(operation: .pairingRedeem, scenario: "server-error", status: 500, expected: .internalError),
    Row(operation: .deviceRegister, scenario: "registered", status: 200, expected: .echo(environment: "sandbox")),
    Row(operation: .deviceRegister, scenario: "registered-unknown-environment", status: 200,
        expected: .echo(environment: PushScenario.unknownEnvironment)),
    Row(operation: .deviceRegister, scenario: "unauthorized", status: 401,
        expected: .index(.deviceRegister, .error, "unauthorized")),
    Row(operation: .deviceRegister, scenario: "push-unavailable", status: 503,
        expected: .index(.deviceRegister, .error, "push-unavailable")),
    Row(operation: .deviceRegister, scenario: "invalid-request", status: 400,
        expected: .index(.deviceRegister, .error, "invalid-request")),
    Row(operation: .deviceRegister, scenario: "payload-too-large", status: 413,
        expected: .index(.deviceRegister, .error, "payload-too-large")),
    Row(operation: .deviceRegister, scenario: "push-not-configured", status: 405, expected: .methodNotAllowed),
    Row(operation: .deviceRegister, scenario: "server-error", status: 500, expected: .internalError),
    Row(operation: .deviceRemove, scenario: "device-removed", status: 204, expected: .empty),
    Row(operation: .deviceRemove, scenario: "unauthorized", status: 401,
        expected: .index(.deviceRegister, .error, "unauthorized")),
    Row(operation: .deviceRemove, scenario: "push-unavailable", status: 503,
        expected: .index(.deviceRegister, .error, "push-unavailable")),
    Row(operation: .deviceRemove, scenario: "push-not-configured", status: 405, expected: .methodNotAllowed),
    Row(operation: .deviceRemove, scenario: "server-error", status: 500, expected: .internalError),
  ]

  /// The push scenario table, written out independently of `scenarioRows`: (operation, scenario) for every row.
  static let specifiedScenarios: Set<String> = [
    "pairing-redeem=redeemed", "pairing-redeem=pairing-refused", "pairing-redeem=device-cap-reached",
    "pairing-redeem=rate-limited", "pairing-redeem=push-unavailable", "pairing-redeem=invalid-request",
    "pairing-redeem=payload-too-large", "pairing-redeem=push-not-configured", "pairing-redeem=server-error",
    "pairing-redeem=timeout",
    "device-register=registered", "device-register=registered-unknown-environment", "device-register=unauthorized",
    "device-register=push-unavailable", "device-register=invalid-request", "device-register=payload-too-large",
    "device-register=push-not-configured", "device-register=server-error", "device-register=timeout",
    "device-remove=device-removed", "device-remove=unauthorized", "device-remove=push-unavailable",
    "device-remove=push-not-configured", "device-remove=server-error", "device-remove=timeout",
  ]

  @Test("The everyScenario table is non-empty and covers every push scenario except timeout")
  func everyScenarioTableIsComplete() {
    #expect(!Self.scenarioRows.isEmpty)
    let covered = Set(Self.scenarioRows.map(\.testDescription))
    #expect(covered.count == Self.scenarioRows.count)
    #expect(covered == Self.specifiedScenarios.filter { !$0.hasSuffix("=timeout") })
  }

  @Test("Every push scenario serves its status and body", arguments: scenarioRows)
  func everyScenario(_ row: Row) async throws {
    let server = try await Self.start()
    try await server.select(scenario: row.scenario, for: row.operation)
    let response = try await Self.call(server, row.operation)
    #expect(response.status == row.status)
    Self.expectPushHeaders(response)
    switch row.expected {
    case .index(let operation, let kind, let scenario):
      #expect(response.body == (try Self.fixture(operation, kind, scenario)))
    case .methodNotAllowed:
      #expect(try Self.object(response.body)["code"] as? String == "METHOD_NOT_ALLOWED")
    case .internalError:
      #expect(response.body == (try Self.fixture(.anyAPI, .error, "internal-error")))
    case .empty:
      #expect(response.body.isEmpty)
    case .echo(let environment):
      try Self.expectEcho(response.body, environment: environment)
    }
    #expect(response.header("Retry-After") == (row.scenario == "rate-limited" ? "60" : nil))
    await server.stop()
  }

  @Test("registered-unknown-environment echoes preferences with an unknown environment")
  func unknownEnvironment() async throws {
    let server = try await Self.start()
    try await server.select(scenario: "registered-unknown-environment", for: .deviceRegister)
    let response = try await Self.call(server, .deviceRegister)
    #expect(response.status == 200)
    try Self.expectEcho(response.body, environment: nil)
    let environment = try #require(try Self.object(response.body)["environment"] as? String)
    #expect(PushEnvironment(rawValue: environment) == nil)
    await server.stop()
  }

  @Test("timeout holds with no response, records status 0 and closes after pushHold", .tags(.realTime))
  func timeoutHolds() async throws {
    let server = try await Self.start(.init(pushCapability: true, pushHold: .milliseconds(300)))
    try await server.select(scenario: "timeout", for: .deviceRegister)

    // A client with a 100 ms timeout gives up first.
    var request = URLRequest(url: server.baseURL.appending(path: "api/push/device"))
    request.httpMethod = "PUT"
    request.timeoutInterval = 0.1
    request.setValue("Bearer \(Self.credential)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = Data(Self.putBody.utf8)
    let session = URLSession(configuration: .ephemeral)
    defer { session.invalidateAndCancel() }
    await #expect(throws: URLError.self) { _ = try await session.data(for: request) }

    // The connection receives nothing and is closed by the mock after the hold.
    let client = try await RawHTTPClient.connect(port: server.port)
    defer { client.cancel() }
    let started = ContinuousClock.now
    client.send(Self.requestText(
      "PUT", "/api/push/device", headers: [Self.bearer, "Content-Type: application/json"], body: Self.putBody,
      close: false))
    #expect(await client.waitForClose(timeout: .seconds(3)))
    let elapsed = ContinuousClock.now - started
    #expect(elapsed >= .milliseconds(250))
    #expect(elapsed < .seconds(2))
    #expect(client.received.isEmpty)

    let records = server.requests.filter { $0.operation == .deviceRegister }
    #expect(!records.isEmpty)
    #expect(records.allSatisfy { $0.status == 0 })
    await server.stop()
  }

  @Test("unreachable is not a scenario; the error points at apply(.unreachable)", arguments: MockOperation.push)
  func unreachableIsNotAScenario(_ operation: MockOperation) async throws {
    let server = try await Self.start()
    do {
      try await server.select(scenario: "unreachable", for: operation)
      Issue.record("select(unreachable) should throw")
    } catch {
      guard case .unknownScenario = error else {
        Issue.record("expected unknownScenario, got \(error)")
        return
      }
      #expect(error.description.contains("apply(.unreachable)"))
    }
    // A read operation's message carries no push hint.
    #expect(!MockServerError.unknownScenario(operation: "overview", scenario: "unreachable").description
      .contains("apply(.unreachable)"))
    await server.stop()
  }

  @Test("device-remove borrows the PUT unauthorized and push-unavailable fixtures; nothing else")
  func removeBorrowsPutErrors() async throws {
    let server = try await Self.start()
    for (scenario, status) in [("unauthorized", 401), ("push-unavailable", 503)] {
      try await server.select(scenario: scenario, for: .deviceRemove)
      let response = try await Self.call(server, .deviceRemove)
      #expect(response.status == status)
      #expect(response.body == (try Self.fixture(.deviceRegister, .error, scenario)))
    }
    await #expect(throws: MockServerError.unknownScenario(operation: "device-remove", scenario: "registered")) {
      try await server.select(scenario: "registered", for: .deviceRemove)
    }
    await #expect(throws: MockServerError.unknownScenario(operation: "device-remove", scenario: "invalid-request")) {
      try await server.select(scenario: "invalid-request", for: .deviceRemove)
    }
    // `typical` restores the default (the push groups' typical entries are request fixtures).
    try await server.select(scenario: "typical", for: .deviceRemove)
    #expect(try await Self.call(server, .deviceRemove).status == 204)
    await server.stop()
  }

  // MARK: - Method dispatch

  static let methodRows: [(method: String, target: String, allow: String, envelope: Bool)] = [
    ("GET", "/api/push/pairings/redeem", "POST", true),
    ("PUT", "/api/push/pairings/redeem", "POST", true),
    ("DELETE", "/api/push/pairings/redeem", "POST", true),
    ("POST", "/api/push/device", "PUT, DELETE", true),
    ("GET", "/api/push/device", "PUT, DELETE", true),
    ("PATCH", "/api/push/device", "PUT, DELETE", true),
    ("POST", "/api/overview", "GET", false),
  ]

  @Test("A wrong method answers 405 with Allow; read paths keep the empty-body answer", arguments: methodRows)
  func methodMismatch(_ row: (method: String, target: String, allow: String, envelope: Bool)) async throws {
    let server = try await Self.start()
    let response = try await Self.call(server, row.method, row.target, headers: [Self.bearer])
    #expect(response.status == 405)
    #expect(response.header("Allow") == row.allow)
    if row.envelope {
      #expect(try Self.object(response.body)["code"] as? String == "METHOD_NOT_ALLOWED")
      #expect(response.header("Cache-Control") == "private, no-store")
    } else {
      #expect(response.body.isEmpty)
      #expect(response.header("Content-Length") == "0")
    }
    await server.stop()
  }

  // MARK: - Switch and request checks

  @Test("Capability off: the session advertises nothing and every push route answers 405, whatever the selection")
  func capabilityOff() async throws {
    let server = try await Self.start(.init())
    let session = try await S.get(server, "/api/session")
    let contract = try #require(try Self.object(session.body)["contract"] as? [String: Any])
    #expect((contract["capabilities"] as? [String]) == [])
    for operation in MockOperation.push {
      try await server.select(scenario: "server-error", for: operation)
      let response = try await Self.call(server, operation)
      #expect(response.status == 405)
      #expect(try Self.object(response.body)["code"] as? String == "METHOD_NOT_ALLOWED")
      #expect(response.header("Cache-Control") == "private, no-store")
    }
    await server.stop()
  }

  @Test("A missing, repeated, non-Bearer or short credential answers 401; a well-formed DELETE answers 204")
  func authorizationChecks() async throws {
    let server = try await Self.start()
    let unauthorized = try Self.fixture(.deviceRegister, .error, "unauthorized")
    let bad: [[String]] = [
      [],
      [Self.bearer, Self.bearer],
      ["Authorization: Basic \(Self.credential)"],
      ["Authorization: Bearer \(String(repeating: "A", count: 42))"],
      ["Authorization: Bearer \(String(repeating: "A", count: 42))="],
    ]
    for headers in bad {
      for method in ["PUT", "DELETE"] {
        let body = method == "PUT" ? Self.putBody : nil
        let response = try await Self.call(
          server, method, "/api/push/device", headers: headers + ["Content-Type: application/json"], body: body)
        #expect(response.status == 401, "\(method) \(headers.count) header(s)")
        #expect(response.body == unauthorized)
      }
    }
    // Redeem carries no credential and is not checked.
    #expect(try await Self.call(server, .pairingRedeem).status == 201)

    let removed = try await Self.call(server, "DELETE", "/api/push/device", headers: [Self.bearer])
    #expect(removed.status == 204)
    #expect(removed.header("Content-Type") == nil)
    #expect(removed.header("Content-Length") == nil)
    await server.stop()
  }

  @Test("The revoke switch from the configuration answers 401 on PUT and DELETE; a redeem turns it off")
  func revokedConfiguration() async throws {
    let server = try await Self.start(.init(pushCapability: true, deviceRevoked: true))
    #expect(try await Self.call(server, .deviceRegister).status == 401)
    #expect(try await Self.call(server, .deviceRemove).status == 401)
    #expect(try await Self.call(server, .pairingRedeem).status == 201)
    #expect(try await Self.call(server, .deviceRegister).status == 200)
    await server.stop()
  }

  @Test("Non-JSON content type or body answers 400; an oversize body 413; chunked 400, both closing")
  func bodyChecks() async throws {
    let server = try await Self.start(.init(pushCapability: true, maxBodyBytes: 512))
    let plain = try await Self.call(
      server, "POST", "/api/push/pairings/redeem", headers: ["Content-Type: text/plain"], body: Self.redeemBody)
    #expect(plain.status == 400)
    #expect(plain.body == (try Self.fixture(.pairingRedeem, .error, "invalid-request")))
    let array = try await Self.call(
      server, "PUT", "/api/push/device", headers: [Self.bearer, "Content-Type: application/json"], body: "[]")
    #expect(array.status == 400)
    #expect(array.body == (try Self.fixture(.deviceRegister, .error, "invalid-request")))
    let missing = try await Self.call(server, "POST", "/api/push/pairings/redeem", headers: [], body: Self.redeemBody)
    #expect(missing.status == 400)

    let large = try await RawHTTPClient.connect(port: server.port)
    defer { large.cancel() }
    large.send(Self.requestText(
      "PUT", "/api/push/device", headers: [Self.bearer, "Content-Type: application/json"],
      body: "{\"x\":\"" + String(repeating: "a", count: 600) + "\"}", close: false))
    let tooLarge = try await large.readResponse()
    #expect(tooLarge.status == 413)
    #expect(tooLarge.body.isEmpty)
    #expect(await large.waitForClose())

    let chunked = try await RawHTTPClient.connect(port: server.port)
    defer { chunked.cancel() }
    chunked.send("PUT /api/push/device HTTP/1.1\r\nHost: 127.0.0.1\r\n\(Self.bearer)\r\n"
      + "Transfer-Encoding: chunked\r\n\r\n2\r\n{}\r\n0\r\n\r\n")
    #expect(try await chunked.readResponse().status == 400)
    #expect(await chunked.waitForClose())
    await server.stop()
  }

  @Test("Two PUTs with bodies on one keep-alive connection are both answered, in order")
  func pipelinedBodies() async throws {
    let server = try await Self.start()
    let second = #"{"apnsToken":"\#(String(repeating: "1", count: 64))","environment":"production","#
      + #""preferences":{"critical":false,"info":true,"warning":false}}"#
    let headers = [Self.bearer, "Content-Type: application/json"]
    let client = try await RawHTTPClient.connect(port: server.port)
    defer { client.cancel() }
    client.send(Self.requestText("PUT", "/api/push/device", headers: headers, body: Self.putBody, close: false)
      + Self.requestText("PUT", "/api/push/device", headers: headers, body: second, close: true))
    #expect(await client.waitForClose())
    let responses = Self.splitResponses(client.received)
    #expect(responses.count == 2)
    guard responses.count == 2 else { return }
    #expect(responses.map(\.status) == [200, 200])
    try Self.expectEcho(responses[0].body)
    let other = try Self.object(responses[1].body)
    #expect(other["environment"] as? String == "production")
    #expect(other["preferences"] as? [String: Bool] == ["critical": false, "info": true, "warning": false])
    await server.stop()
  }

  /// Splits concatenated responses by `Content-Length`.
  static func splitResponses(_ data: Data) -> [(status: Int, body: Data)] {
    var bytes = [UInt8](data)
    var result: [(Int, Data)] = []
    let separator: [UInt8] = Array("\r\n\r\n".utf8)
    while let range = bytes.firstRange(of: separator) {
      let head = String(decoding: bytes[..<range.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
      let status = Int(head.first?.split(separator: " ").dropFirst().first ?? "") ?? 0
      let lengthLine = head.first { $0.lowercased().hasPrefix("content-length:") }
      let length = Int(lengthLine?.split(separator: ":").last?.trimmingCharacters(in: .whitespaces) ?? "0") ?? 0
      guard bytes.count >= range.upperBound + length else { break }
      result.append((status, Data(bytes[range.upperBound..<(range.upperBound + length)])))
      bytes.removeFirst(range.upperBound + length)
    }
    return result
  }

  // MARK: - Unchanged reads and names

  @Test("Fixture loading still succeeds on the real index and the read operations are unchanged")
  func existingSuitesUnchanged() throws {
    let fixtures = try S.fixtures()
    #expect(MockFixtureSet.readOperations == [
      .session, .overview, .alerts, .estate, .timeline, .estateHistory, .targetHistory, .alertHistory, .checkHistory,
    ])
    #expect(fixtures.typical.keys.count == MockFixtureSet.readOperations.count)
    #expect(fixtures.push.redeemed.status == 201)
    #expect(fixtures.push.internalError.status == 500)
    #expect(fixtures.push.issuedCredential == (try Self.object(Self.fixture(.pairingRedeem, .response, "redeemed")))[
      "credential"] as? String)
    let session = try Self.object(fixtures.push.pushCapableSession)
    let typical = try Self.object(Self.fixture(.session, .response, "typical"))
    let capable = try Self.object(Self.fixture(.session, .response, "push-capability"))
    #expect((session["contract"] as? NSDictionary) == (capable["contract"] as? NSDictionary))
    for key in typical.keys where key != "contract" {
      #expect((session[key] as AnyObject?)?.isEqual(typical[key]) ?? (typical[key] == nil), "\(key)")
    }
  }

  @Test("A push fixture missing from the index fails start before binding")
  func missingPushFixtureFailsStart() async throws {
    let dir = try S.contractCopy { $0.operation == ContractOperation.pairingRedeem.rawValue && $0.scenario == "redeemed" }
    defer { try? FileManager.default.removeItem(at: dir) }
    await #expect(throws: MockServerError.self) { _ = try await MockServer.start(contractRoot: dir) }
  }

  @Test("The push operation names round-trip and map to the push ContractOperation cases")
  func mockOperationNames() {
    let expected: [(String, MockOperation, ContractOperation)] = [
      ("pairing-redeem", .pairingRedeem, .pairingRedeem),
      ("device-register", .deviceRegister, .deviceRegister),
      ("device-remove", .deviceRemove, .deviceRemove),
    ]
    for (name, operation, contract) in expected {
      #expect(MockOperation(argument: name) == operation)
      #expect(operation.description == name)
      #expect(operation.contractOperation == contract.rawValue)
      #expect(operation.view == nil)
      #expect(operation.isPush)
      #expect(MockOperation(argument: name + ":x") == nil)
    }
    #expect(MockOperation.push == [.pairingRedeem, .deviceRegister, .deviceRemove, .follow, .unfollow])
    #expect(!MockOperation.overview.isPush)
    let message = MockCLIError.unknownOperation("nope").description
    let order = ["history-checks", "pairing-redeem", "device-register", "device-remove"]
      .compactMap { message.range(of: $0)?.lowerBound }
    #expect(order.count == 4)
    #expect(order == order.sorted())
  }

  // MARK: - Runtime switches

  @Test("setPushCapability swaps only the session's contract member, and off restores the typical bytes")
  func capabilityToggle() async throws {
    let server = try await Self.start(.init())
    let typical = try Self.fixture(.session, .response, "typical")
    #expect(try await S.get(server, "/api/session").body == typical)

    try await server.setPushCapability(true)
    let merged = try Self.object(try await S.get(server, "/api/session").body)
    let typicalObject = try Self.object(typical)
    let capable = try Self.object(try Self.fixture(.session, .response, "push-capability"))
    // The push-capable contract, plus live-activity (follows work whatever the write mode).
    var capableContract = try #require(capable["contract"] as? [String: Any])
    capableContract["capabilities"] = ["live-activity", "push"]
    #expect((merged["contract"] as? NSDictionary) == NSDictionary(dictionary: capableContract))
    #expect(Set(merged.keys) == Set(typicalObject.keys))
    for (key, value) in typicalObject where key != "contract" {
      #expect((merged[key] as? NSObject) == (value as? NSObject), "\(key)")
    }
    #expect(try await Self.call(server, .pairingRedeem).status == 201)

    try await server.setPushCapability(false)
    #expect(try await S.get(server, "/api/session").body == typical)
    #expect(try await Self.call(server, .pairingRedeem).status == 405)

    await server.stop()
    await #expect(throws: MockServerError.stopped) { try await server.setPushCapability(true) }
  }

  @Test("setDeviceRevoked answers 401 on PUT and DELETE; redeem still 201 and turns it off")
  func revokeSwitch() async throws {
    let server = try await Self.start()
    try await server.setDeviceRevoked(true)
    for operation in [MockOperation.deviceRegister, .deviceRemove] {
      let response = try await Self.call(server, operation)
      #expect(response.status == 401)
      #expect(response.body == (try Self.fixture(.deviceRegister, .error, "unauthorized")))
    }
    #expect(try await Self.call(server, .pairingRedeem).status == 201)
    #expect(try await Self.call(server, .deviceRegister).status == 200)
    try await server.setDeviceRevoked(true)
    try await server.setDeviceRevoked(false)
    #expect(try await Self.call(server, .deviceRemove).status == 204)

    await server.stop()
    await #expect(throws: MockServerError.stopped) { try await server.setDeviceRevoked(true) }
  }

  // MARK: - Follows

  static let activityToken = String(repeating: "0", count: 64)
  static let followBody = #"{"activityToken":"\#(activityToken)","startedAt":"2026-01-01T00:00:00.000Z"}"#
  static let json = "Content-Type: application/json"

  static func fingerprint(_ n: Int) -> String { String(format: "%016x", n) }

  static func follow(
    _ server: MockServer, _ fingerprint: String, body: String = followBody, headers: [String] = [bearer, json]
  ) async throws -> RawHTTPClient.Response {
    try await call(server, "PUT", "/api/push/device/follows/\(fingerprint)", headers: headers, body: body)
  }

  static func unfollow(_ server: MockServer, _ fingerprint: String) async throws -> RawHTTPClient.Response {
    try await call(server, "DELETE", "/api/push/device/follows/\(fingerprint)", headers: [bearer])
  }

  @Test("PUT follow answers 200 {endsAt: startedAt + 8 h, fingerprint} and records the fingerprint")
  func followTypical() async throws {
    let server = try await Self.start()
    let response = try await Self.follow(server, Self.fingerprint(1))
    #expect(response.status == 200)
    Self.expectPushHeaders(response)
    // The contract's `followed` fixture is exactly this exchange.
    #expect(try Self.object(response.body) as NSDictionary
      == (try Self.object(Self.fixture(.follow, .response, "followed"))) as NSDictionary)
    #expect(try await server.followedFingerprints() == [Self.fingerprint(1)])
    // The contract accepts an upper-case token.
    let upper = try String(decoding: Self.fixture(.follow, .request, "request-token-uppercase"), as: UTF8.self)
    #expect(try await Self.follow(server, Self.fingerprint(2), body: upper).status == 200)
    await server.stop()
  }

  @Test("The follow limit answers 409 follow-limit at the 4th distinct fingerprint; refollowing still answers 200")
  func followLimit() async throws {
    let server = try await Self.start()
    for n in 1...LiveActivityLimits.maxFollowsPerDevice {
      #expect(try await Self.follow(server, Self.fingerprint(n)).status == 200)
    }
    let fourth = try await Self.follow(server, Self.fingerprint(4))
    #expect(fourth.status == 409)
    #expect(fourth.body == (try Self.fixture(.follow, .error, "follow-limit")))
    #expect(try Self.object(fourth.body)["details"] as? [String: String] == ["reason": "follow-limit"])
    #expect(try await server.followedFingerprints() == (1...3).map(Self.fingerprint))
    // An already-followed fingerprint is a refresh, not a new follow.
    #expect(try await Self.follow(server, Self.fingerprint(2)).status == 200)
    await server.stop()
  }

  @Test("A repeat PUT replaces the follow: one entry, endsAt from the new startedAt")
  func followReplaces() async throws {
    let server = try await Self.start()
    #expect(try await Self.follow(server, Self.fingerprint(1)).status == 200)
    #expect(try await Self.follow(server, Self.fingerprint(2)).status == 200)
    let body = #"{"activityToken":"\#(String(repeating: "f", count: 200))","startedAt":"2026-01-02T03:04:05Z"}"#
    let again = try await Self.follow(server, Self.fingerprint(1), body: body)
    #expect(again.status == 200)
    #expect(try Self.object(again.body) as NSDictionary
      == ["endsAt": "2026-01-02T11:04:05.000Z", "fingerprint": Self.fingerprint(1)] as NSDictionary)
    #expect(try await server.followedFingerprints() == [Self.fingerprint(1), Self.fingerprint(2)])
    await server.stop()
  }

  @Test("DELETE follow always answers 204: followed, not followed, or not a fingerprint")
  func unfollowAlways204() async throws {
    let server = try await Self.start()
    #expect(try await Self.follow(server, Self.fingerprint(1)).status == 200)
    #expect(try await Self.follow(server, Self.fingerprint(2)).status == 200)
    for target in [Self.fingerprint(1), Self.fingerprint(1), Self.fingerprint(9), "not-a-fingerprint"] {
      let response = try await Self.unfollow(server, target)
      #expect(response.status == 204)
      Self.expectPushHeaders(response)
    }
    #expect(try await server.followedFingerprints() == [Self.fingerprint(2)])
    await server.stop()
  }

  @Test("setDeviceRevoked(true) clears the follows and follow calls answer 401 until a redeem")
  func revokeClearsFollows() async throws {
    let server = try await Self.start()
    for n in 1...3 { #expect(try await Self.follow(server, Self.fingerprint(n)).status == 200) }
    try await server.setDeviceRevoked(true)
    #expect(try await server.followedFingerprints() == [])
    #expect(try await Self.follow(server, Self.fingerprint(1)).status == 401)
    #expect(try await Self.unfollow(server, Self.fingerprint(1)).status == 401)
    #expect(try await Self.call(server, .pairingRedeem).status == 201)
    #expect(try await Self.follow(server, Self.fingerprint(4)).status == 200)
    // Turning revoke off clears nothing.
    try await server.setDeviceRevoked(false)
    #expect(try await server.followedFingerprints() == [Self.fingerprint(4)])
    await server.stop()
  }

  @Test("Follow checks: capability off 405, bad bearer 401, invalid body 400, bad fingerprint 404 alert-not-found")
  func followRejections() async throws {
    let server = try await Self.start()
    let invalid = try Self.fixture(.follow, .error, "invalid-request")
    let bodies = [
      try String(decoding: Self.fixture(.follow, .request, "request-reject-started-at"), as: UTF8.self),
      try String(decoding: Self.fixture(.follow, .request, "request-reject-token-too-long"), as: UTF8.self),
      try String(decoding: Self.fixture(.follow, .request, "request-reject-unknown-member"), as: UTF8.self),
      #"{"activityToken":"\#(String(repeating: "0", count: 63))","startedAt":"2026-01-01T00:00:00.000Z"}"#,
      #"{"activityToken":"\#(String(repeating: "g", count: 64))","startedAt":"2026-01-01T00:00:00.000Z"}"#,
      #"{"activityToken":"\#(Self.activityToken)"}"#,
      #"{"activityToken":1,"startedAt":"2026-01-01T00:00:00.000Z"}"#,
      "[]",
      "not json",
    ]
    for body in bodies {
      let response = try await Self.follow(server, Self.fingerprint(1), body: body)
      #expect(response.status == 400, "\(body)")
      #expect(response.body == invalid)
    }
    #expect(try await Self.follow(server, Self.fingerprint(1), headers: [Self.bearer, "Content-Type: text/plain"])
      .status == 400)
    let notFound = try Self.fixture(.follow, .error, "alert-not-found")
    for target in ["000000000000000A", "00000000000001", "00000000000000001", "zzzzzzzzzzzzzzzz"] {
      let response = try await Self.follow(server, target)
      #expect(response.status == 404, "\(target)")
      #expect(response.body == notFound)
      #expect(try Self.object(response.body)["details"] as? [String: String] == ["reason": "alert-not-found"])
    }
    #expect(try await Self.follow(server, Self.fingerprint(1), headers: [Self.json]).status == 401)
    #expect(try await server.followedFingerprints() == [])
    try await server.setPushCapability(false)
    #expect(try await Self.follow(server, Self.fingerprint(1)).status == 405)
    #expect(try await Self.unfollow(server, Self.fingerprint(1)).status == 405)
    await server.stop()
  }

  @Test("A follow selection or override answers instead of the modelled follow")
  func followSelection() async throws {
    let server = try await Self.start()
    try await server.select(scenario: "push-unavailable", for: .follow)
    let unavailable = try await Self.follow(server, Self.fingerprint(1))
    #expect(unavailable.status == 503)
    #expect(unavailable.body == (try Self.fixture(.follow, .error, "push-unavailable")))
    try await server.select(scenario: "unauthorized", for: .unfollow)
    #expect(try await Self.unfollow(server, Self.fingerprint(1)).status == 401)
    #expect(try await server.followedFingerprints() == [])
    await server.stop()
  }

  // MARK: - Redaction

  @Test("MockRedaction replaces x-pulse-device and keeps only the activity token's last 6 characters")
  func deviceHeaderRedactionUnit() throws {
    let credential = String(repeating: "A", count: 43)
    let request = try S.request("/api/session", headers: ["X-Pulse-Device: \(credential)", "Idempotency-Key: k-1"])
    let headers = MockRedaction.headers(request.headers)
    #expect(headers["x-pulse-device"] == "<redacted>")
    #expect(headers["idempotency-key"] == "k-1")
    let token = String(repeating: "0", count: 58) + "abcdef"
    let body = try #require(MockRedaction.body(Data(#"{"activityToken":"\#(token)","startedAt":"x"}"#.utf8)))
    #expect(try Self.object(body)["activityToken"] as? String == "\u{2026}abcdef")
    #expect(try Self.object(#require(MockRedaction.body(Data(#"{"activityToken":7}"#.utf8))))["activityToken"]
      as? String == "<redacted>")
    let summary = MockAuthorizationSummary(deviceValues: [credential], issuedCredential: credential)
    #expect(summary.description == "count=1 scheme=none wellFormed=true matchesIssued=true")
    #expect(!summary.description.contains(credential))
    let none = MockAuthorizationSummary(deviceValues: [], issuedCredential: credential)
    #expect(none.count == 0 && !none.wellFormed && !none.matchesIssuedCredential && none.scheme == nil)
    let bad = MockAuthorizationSummary(deviceValues: ["Bearer \(credential)", credential], issuedCredential: credential)
    #expect(bad.count == 2 && !bad.wellFormed && !bad.matchesIssuedCredential && bad.scheme == nil)
  }

  @Test("Recorded requests redact X-Pulse-Device and activityToken; no record or description holds the credential")
  func deviceAndActivityTokenRedaction() async throws {
    let server = try await Self.start(.init(pushCapability: true, writes: .available))
    let issued = try #require(try S.fixtures().push.issuedCredential)
    let token = String(repeating: "0", count: 58) + "abcdef"
    let follow = try await Self.follow(
      server, Self.fingerprint(1),
      body: #"{"activityToken":"\#(token)","startedAt":"2026-01-01T00:00:00.000Z"}"#,
      headers: ["Authorization: Bearer \(issued)", Self.json])
    #expect(follow.status == 200)
    let ack = try await Self.call(
      server, "POST", "/api/mutations/acks",
      headers: ["X-Pulse-Device: \(issued)", Self.json, "Idempotency-Key: key-00000001"],
      body: #"{"fingerprint":"0000000000000001"}"#)
    #expect(ack.status == 200)
    _ = try await S.get(server, "/api/session", headers: ["X-Pulse-Device: \(issued)"])

    let records = server.requests
    #expect(records.count == 3)
    for record in records {
      let texts = Array(record.headers.values) + [record.redactedBody.map { String(decoding: $0, as: UTF8.self) } ?? ""]
        + [record.authorization.description, record.deviceHeader.description, String(describing: record),
           String(reflecting: record)]
      for text in texts {
        #expect(!text.contains(issued))
        #expect(!text.contains(token))
      }
    }
    let followRecord = try #require(records.first)
    #expect(try Self.object(#require(followRecord.redactedBody))["activityToken"] as? String == "\u{2026}abcdef")
    #expect(followRecord.deviceHeader.count == 0)
    #expect(followRecord.authorization.matchesIssuedCredential)
    for record in records.dropFirst() {
      #expect(record.headers["x-pulse-device"] == "<redacted>")
      #expect(record.deviceHeader.count == 1)
      #expect(record.deviceHeader.scheme == nil)
      #expect(record.deviceHeader.wellFormed)
      #expect(record.deviceHeader.matchesIssuedCredential)
      #expect(record.authorization.count == 0)
    }
    #expect(records[1].headers["idempotency-key"] == "key-00000001")
    await server.stop()
  }

  // MARK: - Redaction

  @Test("Recorded requests carry no credential, pairing token or full APNs token")
  func redaction() async throws {
    let server = try await Self.start()
    let issued = try #require(try Self.object(try Self.fixture(.pairingRedeem, .response, "redeemed"))["credential"]
      as? String)
    let apnsToken = String(repeating: "0", count: 64)
    #expect(try await Self.call(server, .pairingRedeem).status == 201)
    let put = try await Self.call(
      server, "PUT", "/api/push/device",
      headers: ["Authorization: Bearer \(issued)", "Cookie: session=\(issued)", "Content-Type: application/json"],
      body: Self.putBody)
    #expect(put.status == 200)

    let records = server.requests
    #expect(records.count == 2)
    for record in records {
      let texts = Array(record.headers.values) + [record.redactedBody.map { String(decoding: $0, as: UTF8.self) } ?? ""]
        + [record.authorization.description, String(describing: record)]
      for text in texts {
        #expect(!text.contains(issued))
        #expect(!text.contains(Self.pairToken))
        #expect(!text.contains(apnsToken))
      }
    }

    let redeem = try #require(records.first { $0.operation == .pairingRedeem })
    #expect(redeem.authorization.count == 0)
    #expect(redeem.authorization.scheme == nil)
    let redeemBody = try Self.object(try #require(redeem.redactedBody))
    #expect(redeemBody["token"] as? String == "<redacted>")
    #expect(redeemBody["displayName"] as? String == "iPhone")

    let register = try #require(records.first { $0.operation == .deviceRegister })
    #expect(register.headers["authorization"] == "<redacted>")
    #expect(register.headers["cookie"] == "<redacted>")
    #expect(register.headers["content-type"] == "application/json")
    #expect(register.authorization.count == 1)
    #expect(register.authorization.scheme == "Bearer")
    #expect(register.authorization.wellFormed)
    #expect(register.authorization.matchesIssuedCredential)
    #expect(register.authorization.description == "count=1 scheme=Bearer wellFormed=true matchesIssued=true")
    let registerBody = try Self.object(try #require(register.redactedBody))
    #expect(registerBody["apnsToken"] as? String == "\u{2026}000000")
    #expect(registerBody["environment"] as? String == "sandbox")

    // A placeholder credential that is not the issued one, a non-JSON body and an empty body.
    _ = try await Self.call(server, "PUT", "/api/push/device",
                            headers: [Self.bearer, "Content-Type: text/plain"], body: "hello")
    _ = try await Self.call(server, .deviceRemove)
    let plain = try #require(server.requests.dropFirst(2).first)
    #expect(plain.redactedBody == Data("<non-json 5 bytes>".utf8))
    #expect(!plain.authorization.matchesIssuedCredential)
    #expect(plain.authorization.wellFormed)
    let remove = try #require(server.requests.last)
    #expect(remove.redactedBody == nil)
    await server.stop()
  }

  /// Lines of `text` that log or describe and interpolate a request body or a header value.
  static func leakingLines(_ text: String) -> [Int] {
    let markers = ["logger", "Logger", "log(", ".debug(", ".info(", ".notice(", ".error(", ".fault(", "print(",
                   "description"]
    let leak = /\\\([^)]*(request\.body|headers\[)/
    var result: [Int] = []
    for (index, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
      let line = raw.range(of: "//").map { raw[..<$0.lowerBound] } ?? raw
      guard markers.contains(where: { line.contains($0) }), line.contains(leak) else { continue }
      result.append(index + 1)
    }
    return result
  }

  @Test("PushRoutes.swift and MockServer.swift never interpolate a body or header value into a log or description",
        .tags(.sourceScan))
  func redactionSourceScan() throws {
    for file in ["PushRoutes.swift", "MockServer.swift"] {
      let text = try SourceTree.read("Packages/PulseKit/Sources/PulseMock/\(file)")
      #expect(!text.isEmpty)
      #expect(Self.leakingLines(text) == [], "\(file)")
    }
    // The scanner can fail.
    #expect(Self.leakingLines(#"logger.debug("\(request.body)")"#) == [1])
    #expect(Self.leakingLines(#"  public var description: String { "\(request.headers["authorization"])" }"#) == [1])
    #expect(Self.leakingLines(#"// logger.debug("\(request.body)")"#) == [])
    #expect(Self.leakingLines(#"let body = request.body"#) == [])
  }

  // MARK: - CLI

  @Test("pulse-mock parses the push flags, scenarios and interactive switch commands")
  func cliParsing() async throws {
    let options = try MockCLIOptions.parse(
      ["--push-capability", "--revoked", "--scenario", "device-remove=timeout"])
    #expect(options.pushCapability)
    #expect(options.deviceRevoked)
    #expect(options.scenarios == [.deviceRemove: "timeout"])
    #expect(options.configuration.pushCapability)
    #expect(options.configuration.deviceRevoked)
    #expect(options.configuration.scenarios == [.deviceRemove: "timeout"])
    let defaults = try MockCLIOptions.parse([])
    #expect(!defaults.configuration.pushCapability)
    #expect(!defaults.configuration.deviceRevoked)
    #expect(throws: MockCLIError.unknownOperation("device-remove:x")) {
      try MockCLIOptions.parse(["--scenario", "device-remove:x=timeout"])
    }
    for flag in ["--push-capability", "--revoked"] { #expect(MockCLIOptions.usage.contains(flag)) }
    for command in ["push on|off", "revoke on|off"] { #expect(MockCLIOptions.interactiveHelp.contains(command)) }

    #expect(MockCLICommand(line: "push on") == .push(true))
    #expect(MockCLICommand(line: "push off") == .push(false))
    #expect(MockCLICommand(line: "revoke on") == .revoke(true))
    #expect(MockCLICommand(line: "revoke off") == .revoke(false))
    #expect(MockCLICommand(line: "push maybe") == .unknown("push maybe"))
    #expect(MockCLICommand(line: "revoke") == .unknown("revoke"))
    #expect(MockCLICommand(line: "push on now") == .unknown("push on now"))

    let server = try await Self.start(options.configuration)
    var status = await MockCLICommand(line: "status").run(on: server)
    #expect(status.contains("push capability on"))
    #expect(status.contains("revoked on"))
    #expect(await MockCLICommand(line: "push off").run(on: server) == "push capability off")
    #expect(await MockCLICommand(line: "revoke off").run(on: server) == "revoke off")
    status = await MockCLICommand(line: "status").run(on: server)
    #expect(status.contains("push capability off"))
    #expect(status.contains("revoked off"))
    _ = await MockCLICommand(line: "push on").run(on: server)
    _ = try await Self.call(server, .deviceRegister)
    let requests = await MockCLICommand(line: "requests").run(on: server)
    #expect(requests == "200 PUT /api/push/device count=1 scheme=Bearer wellFormed=true matchesIssued=false")
    #expect(!requests.contains(Self.credential))
    await server.stop()
    #expect(await MockCLICommand(line: "push on").run(on: server) == MockServerError.stopped.description)
  }
}
