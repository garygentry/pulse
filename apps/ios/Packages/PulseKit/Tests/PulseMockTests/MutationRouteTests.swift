import Foundation
import PulseKit
import Testing
@testable import PulseMock

@Suite("Mutation routes", .tags(.fixtures))
struct MutationRouteTests {
  typealias S = MockTestSupport

  // MARK: - Helpers

  /// A placeholder device credential: 43 base64url characters.
  static let credential = String(repeating: "A", count: 43)
  static let device = "X-Pulse-Device: \(credential)"
  static let json = "Content-Type: application/json"
  static let key = "Idempotency-Key: key-00000001"
  static let good = [device, json, key]

  static let fingerprint = "0000000000000001"
  static let ackBody = #"{"fingerprint":"0000000000000001"}"#
  static let silenceBody =
    #"{"endsAt":"2026-01-01T01:00:00.000Z","fingerprint":"0000000000000001","#
    + #""matchers":[{"name":"alertname","value":"Placeholder"}],"rationale":"Planned maintenance window"}"#
  static let expireBody = #"{"silenceId":"silence-1"}"#

  static let paths: [(String, MockRoute, MockOperation, String)] = [
    ("/api/mutations/acks", .mutationAck, .acknowledge, ackBody),
    ("/api/mutations/acks/remove", .mutationAckRemove, .removeAcknowledgement, ackBody),
    ("/api/mutations/silences", .mutationSilence, .createSilence, silenceBody),
    ("/api/mutations/silences/expire", .mutationSilenceExpire, .expireSilence, expireBody),
  ]

  /// A request parsed from text, body and `Content-Length` included.
  static func request(
    _ target: String = "/api/mutations/acks", method: String = "POST", headers: [String] = good,
    body: String? = ackBody
  ) throws -> HTTPRequest {
    var parser = HTTPParser(maxHeaderBytes: 16_384, maxBodyBytes: 17_408)
    var lines = ["\(method) \(target) HTTP/1.1", "Host: 127.0.0.1"] + headers
    if let body { lines.append("Content-Length: \(body.utf8.count)") }
    parser.append(Data((lines.joined(separator: "\r\n") + "\r\n\r\n" + (body ?? "")).utf8))
    return try #require(try parser.next())
  }

  static let pushOn = PushSwitches(capability: true, revoked: false)

  /// The full router reply with `writes` threaded through.
  static func reply(
    _ request: HTTPRequest, writes: inout WriteSwitches, push: PushSwitches = pushOn,
    selection: MockSelection = .none, condition: MockCondition = .normal, now: Date = .now
  ) throws -> MockReply {
    MockRouter.reply(
      to: request, route: MockRouter.match(request), condition: condition, fixtures: try S.fixtures(),
      playback: try S.playback(), ticks: try S.initialTicks(), selection: selection, push: push,
      pushHold: .seconds(7), writes: &writes, now: now)
  }

  /// The response of a reply that is not a hold or a stream (a `.delayed` one unwrapped).
  static func response(_ reply: MockReply) throws -> HTTPResponse {
    switch reply {
    case .response(let response), .delayed(let response, _): return response
    default: throw RawHTTPError(description: "expected a response, got \(reply)")
    }
  }

  static func respond(
    _ request: HTTPRequest, mode: MockWriteMode = .available, push: PushSwitches = pushOn,
    selection: MockSelection = .none
  ) throws -> HTTPResponse {
    var writes = WriteSwitches(mode: mode)
    return try response(reply(request, writes: &writes, push: push, selection: selection))
  }

  static func object(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  /// Checks a refusal envelope: status, code, `details.reason`, and `details.requestId` equal to `x-request-id`.
  static func expectRefusal(
    _ response: HTTPResponse, _ status: Int, _ code: String, _ reason: MutationRefusalReason,
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    #expect(response.status == status, sourceLocation: sourceLocation)
    let envelope = try object(response.body)
    #expect(envelope["code"] as? String == code, sourceLocation: sourceLocation)
    let details = try #require(envelope["details"] as? [String: Any], sourceLocation: sourceLocation)
    #expect(details["reason"] as? String == reason.rawValue, sourceLocation: sourceLocation)
    #expect(details["requestId"] as? String == response.header("x-request-id"), sourceLocation: sourceLocation)
    #expect(envelope["message"] is String, sourceLocation: sourceLocation)
    expectMutationHeaders(response, sourceLocation: sourceLocation)
  }

  static func expectMutationHeaders(_ response: HTTPResponse, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(response.header("Cache-Control") == "private, no-store", sourceLocation: sourceLocation)
    #expect(response.header("x-request-id")?.hasPrefix("req_mock_") == true, sourceLocation: sourceLocation)
  }

  // MARK: - Rows 1–8, in order

  @Test("Row 1: writes unsupported answers 404 API_NOT_FOUND before any header or body check")
  func row1Unsupported() throws {
    let response = try Self.respond(try Self.request(headers: [], body: "x"), mode: .unsupported)
    #expect(response.status == 404)
    #expect(response.body == (try S.fixture(.anyAPI, .error, "api-not-found")))
    Self.expectMutationHeaders(response)
  }

  @Test("Row 2: denied proxy answers 401 HTML before the device header is checked")
  func row2Proxy() throws {
    let response = try Self.respond(try Self.request(headers: [], body: "x"), mode: .denied(.proxy))
    #expect(response.status == 401)
    #expect(response.header("Content-Type") == "text/html; charset=utf-8")
    #expect(response.body == MockRouter.nonPulseBody)
    Self.expectMutationHeaders(response)
  }

  @Test("Row 3: no X-Pulse-Device, or header-dropped, answers 403 cross-origin before the device is checked")
  func row3CrossOrigin() throws {
    let revoked = PushSwitches(capability: true, revoked: true)
    try Self.expectRefusal(
      try Self.respond(try Self.request(headers: [Self.json, Self.key], body: "x"), push: revoked),
      403, "INVALID_REQUEST", .crossOrigin)
    try Self.expectRefusal(
      try Self.respond(try Self.request(), mode: .denied(.headerDropped)), 403, "INVALID_REQUEST", .crossOrigin)
  }

  @Test("Row 4: a repeated or malformed header, a revoked device or push off answers 401 device-unauthorized",
        arguments: 0..<5)
  func row4DeviceUnauthorized(_ variant: Int) throws {
    var headers = [Self.device, Self.json, Self.key]
    var push = Self.pushOn
    switch variant {
    case 0: headers.append(Self.device)
    case 1: headers[0] = "X-Pulse-Device: " + String(repeating: "A", count: 42)
    case 2: headers[0] = "X-Pulse-Device: " + String(repeating: "A", count: 42) + "="
    case 3: push.revoked = true
    default: push.capability = false
    }
    // A forced refusal and a bad body would answer later rows; row 4 wins.
    let response = try Self.respond(
      try Self.request(headers: headers, body: "x"), mode: .denied(.refused(.writeFailed)), push: push)
    try Self.expectRefusal(response, 401, "UNAUTHORIZED", .deviceUnauthorized)
  }

  @Test("Row 5: a forced refusal answers its status and code before the body is checked")
  func row5Refused() throws {
    let response = try Self.respond(
      try Self.request(headers: [Self.device], body: "x"), mode: .denied(.refused(.alertNotFiring)))
    try Self.expectRefusal(response, 404, "TARGET_NOT_FOUND", .alertNotFiring)
  }

  static let invalidBodies: [([String], String?, String)] = [
    ([device, "Content-Type: text/plain", key], ackBody, "/api/mutations/acks"),
    ([device, key], ackBody, "/api/mutations/acks"),
    ([device, json, json, key], ackBody, "/api/mutations/acks"),
    ([device, json, key], nil, "/api/mutations/acks"),
    ([device, json, key], "[1]", "/api/mutations/acks"),
    ([device, json, key], "{", "/api/mutations/acks"),
    ([device, json, key], #"{"fingerprint":1}"#, "/api/mutations/acks"),
    ([device, json, key], #"{"fingerprint":"a","note":2}"#, "/api/mutations/acks"),
    ([device, json, key], #"{"note":"a"}"#, "/api/mutations/acks/remove"),
    ([device, json, key], #"{"fingerprint":"a","endsAt":"x","rationale":"y"}"#, "/api/mutations/silences"),
    ([device, json, key], #"{"rationale":"y"}"#, "/api/mutations/silences/expire"),
    // A bad body is refused before a missing key.
    ([device, json], "{}", "/api/mutations/acks"),
  ]

  @Test("Row 6: a non-JSON content type or body, or a missing or mistyped member, answers 400 invalid-body",
        arguments: invalidBodies)
  func row6InvalidBody(_ headers: [String], _ body: String?, _ target: String) throws {
    let response = try Self.respond(try Self.request(target, headers: headers, body: body))
    try Self.expectRefusal(response, 400, "INVALID_REQUEST", .invalidBody)
  }

  @Test("Row 7: a JSON body over MutationLimits.bodyBytes answers 413 body-too-large before the key is checked")
  func row7BodyTooLarge() throws {
    let body = Self.paddedAck(bytes: MutationLimits.bodyBytes + 1)
    let response = try Self.respond(try Self.request(headers: [Self.device, Self.json], body: body))
    try Self.expectRefusal(response, 413, "INVALID_REQUEST", .bodyTooLarge)
    let atLimit = Self.paddedAck(bytes: MutationLimits.bodyBytes)
    #expect(try Self.respond(try Self.request(body: atLimit)).status == 200)
  }

  /// An ack body with a `note` padding it to exactly `bytes` bytes.
  static func paddedAck(bytes: Int) -> String {
    let prefix = #"{"fingerprint":"0000000000000001","note":""#
    let suffix = #""}"#
    return prefix + String(repeating: "n", count: bytes - prefix.utf8.count - suffix.utf8.count) + suffix
  }

  @Test("Row 8: an Idempotency-Key missing, repeated or invalid answers 400 missing-idempotency-key", arguments: [
    [device, json],
    [device, json, key, key],
    [device, json, "Idempotency-Key: short"],
    [device, json, "Idempotency-Key: has.dot.in.it"],
    [device, json, "Idempotency-Key: " + String(repeating: "k", count: 129)],
  ])
  func row8MissingKey(_ headers: [String]) throws {
    let response = try Self.respond(try Self.request(headers: headers))
    try Self.expectRefusal(response, 400, "INVALID_REQUEST", .missingIdempotencyKey)
  }

  // MARK: - Row 9: replay

  @Test("Row 9: the same key and body replays the stored response; a different body is 409 idempotency-conflict")
  func row9Replay() throws {
    var writes = WriteSwitches(mode: .available)
    let first = try Self.response(Self.reply(try Self.request(), writes: &writes))
    #expect(first.status == 200)
    #expect(first.header("Idempotency-Replayed") == nil)
    #expect(writes.replay.count == 1)

    let again = try Self.response(Self.reply(try Self.request(), writes: &writes))
    #expect(again.status == 200)
    #expect(again.body == first.body)
    #expect(again.header("Idempotency-Replayed") == "true")
    #expect(again.header("x-request-id") == first.header("x-request-id"))
    #expect(again.header("Cache-Control") == "private, no-store")

    let other = #"{"fingerprint":"0000000000000002"}"#
    let conflict = try Self.response(Self.reply(try Self.request(body: other), writes: &writes))
    try Self.expectRefusal(conflict, 409, "INVALID_REQUEST", .idempotencyConflict)

    // The same key on another route is a different write.
    let remove = try Self.response(Self.reply(try Self.request("/api/mutations/acks/remove"), writes: &writes))
    #expect(remove.status == 200)
    #expect(remove.header("Idempotency-Replayed") == nil)
    #expect(writes.replay.count == 2)
  }

  @Test("Row 12: refusals are never stored for replay")
  func refusalsNotStored() throws {
    var writes = WriteSwitches(mode: .denied(.refused(.writePathDegraded)))
    let refused = try Self.response(Self.reply(try Self.request(), writes: &writes))
    try Self.expectRefusal(refused, 503, "SOURCE_UNAVAILABLE", .writePathDegraded)
    #expect(writes.replay.isEmpty)
    writes.mode = .available
    let applied = try Self.response(Self.reply(try Self.request(), writes: &writes))
    #expect(applied.status == 200)
    #expect(applied.header("Idempotency-Replayed") == nil)

    var selected = WriteSwitches(mode: .available)
    let refusedFixture = MockSelection(selections: [
      .acknowledge: ServerState.SelectedBody(
        scenario: "refused-audit-unavailable",
        body: MockFixtureSet.Body(
          status: 503, data: try S.fixture(.acknowledge, .error, "refused-audit-unavailable"))),
    ])
    #expect(try Self.response(Self.reply(try Self.request(), writes: &selected, selection: refusedFixture)).status == 503)
    #expect(selected.replay.isEmpty)
  }

  // MARK: - Row 10: override and selection

  @Test("Row 10: an override answers 200 with its body and is stored for replay")
  func row10Override() throws {
    let body = Data(#"{"outcome":"succeeded","requestId":"r","result":{}}"#.utf8)
    var writes = WriteSwitches(mode: .available)
    let selection = MockSelection(overrides: [.acknowledge: body])
    let response = try Self.response(Self.reply(try Self.request(), writes: &writes, selection: selection))
    #expect(response.status == 200)
    #expect(response.body == body)
    Self.expectMutationHeaders(response)
    let replayed = try Self.response(Self.reply(try Self.request(), writes: &writes))
    #expect(replayed.body == body)
    #expect(replayed.header("Idempotency-Replayed") == "true")
  }

  @Test("Row 10: a timeout selection holds; another selection serves its fixture")
  func row10Selection() throws {
    var writes = WriteSwitches(mode: .available)
    let timeout = MockSelection(selections: [
      .acknowledge: ServerState.SelectedBody(scenario: "timeout", body: MockFixtureSet.Body(status: 0, data: Data())),
    ])
    guard case .hold(let duration) = try Self.reply(try Self.request(), writes: &writes, selection: timeout) else {
      Issue.record("expected a hold")
      return
    }
    #expect(duration == .seconds(7))
    #expect(writes.replay.isEmpty)

    let failed = try S.fixture(.acknowledge, .error, "failed-write-failed")
    let selection = MockSelection(selections: [
      .acknowledge: ServerState.SelectedBody(
        scenario: "failed-write-failed", body: MockFixtureSet.Body(status: 500, data: failed)),
    ])
    let response = try Self.response(Self.reply(try Self.request(), writes: &writes, selection: selection))
    #expect(response.status == 500)
    #expect(response.body == failed)
    Self.expectMutationHeaders(response)
  }

  // MARK: - Row 11: default success

  @Test("Row 11: the default success is synthesized from the request, per route", arguments: paths)
  func row11Success(_ target: String, _ route: MockRoute, _ operation: MockOperation, _ body: String) throws {
    var writes = WriteSwitches(mode: .available, sequence: 41)
    let now = Date(timeIntervalSince1970: 1_767_225_600)  // 2026-01-01T00:00:00Z
    let request = try Self.request(target, body: body)
    #expect(try MockRouter.match(request).get() == route)
    let response = try Self.response(Self.reply(request, writes: &writes, now: now))
    #expect(response.status == 200)
    #expect(response.header("Content-Type") == "application/json; charset=utf-8")
    #expect(response.header("x-request-id") == "req_mock_42")
    let object = try Self.object(response.body)
    #expect(object["outcome"] as? String == "succeeded")
    #expect(object["requestId"] as? String == "req_mock_42")
    let result = try #require(object["result"] as? NSDictionary)
    let expected: NSDictionary = switch route {
      case .mutationAck: ["fingerprint": Self.fingerprint, "at": "2026-01-01T00:00:00.000Z"]
      case .mutationAckRemove: ["fingerprint": Self.fingerprint, "removed": true]
      case .mutationSilence: ["silenceId": "mock-silence-42", "endsAt": "2026-01-01T01:00:00.000Z"]
      default: ["silenceId": "silence-1"]
    }
    #expect(result == expected)
    #expect(writes.replay[ReplayKey(operation: operation, key: "key-00000001")] != nil)
  }

  // MARK: - Row 12: latency

  @Test("Row 12: with latency every mutation response is delayed; without it none is")
  func row12Delayed() throws {
    var writes = WriteSwitches(mode: .available, latency: .milliseconds(250))
    guard case .delayed(let response, let delay) = try Self.reply(try Self.request(), writes: &writes) else {
      Issue.record("expected a delayed reply")
      return
    }
    #expect(delay == .milliseconds(250))
    #expect(response.status == 200)
    guard case .delayed(let refused, _) = try Self.reply(try Self.request(headers: []), writes: &writes) else {
      Issue.record("expected a delayed refusal")
      return
    }
    #expect(refused.status == 403)
    #expect(MockReply.delayed(refused, delay).status == 403)

    var immediate = WriteSwitches(mode: .available)
    guard case .response = try Self.reply(try Self.request(), writes: &immediate) else {
      Issue.record("expected an immediate response")
      return
    }
  }

  @Test(".nonPulse still wins for a mutation path")
  func nonPulseWins() throws {
    var writes = WriteSwitches(mode: .available)
    let response = try Self.response(Self.reply(try Self.request(), writes: &writes, condition: .nonPulse))
    #expect(response.status == 200)
    #expect(response.body == MockRouter.nonPulseBody)
    #expect(writes.sequence == 0)
  }

  // MARK: - Refusal table

  static let expectedRefusals: [MutationRefusalReason: (Int, String)] = [
    .untrustedIdentity: (403, "INVALID_REQUEST"), .crossOrigin: (403, "INVALID_REQUEST"),
    .capabilityFalse: (403, "INVALID_REQUEST"), .clientNotPermitted: (403, "INVALID_REQUEST"),
    .deviceUnauthorized: (401, "UNAUTHORIZED"),
    .writePathDegraded: (503, "SOURCE_UNAVAILABLE"), .auditUnavailable: (503, "SOURCE_UNAVAILABLE"),
    .invalidBody: (400, "INVALID_REQUEST"), .missingIdempotencyKey: (400, "INVALID_REQUEST"),
    .bodyTooLarge: (413, "INVALID_REQUEST"),
    .idempotencyConflict: (409, "INVALID_REQUEST"), .staleProposal: (409, "INVALID_REQUEST"),
    .alertNotFiring: (404, "TARGET_NOT_FOUND"), .silenceGone: (404, "TARGET_NOT_FOUND"),
    .entityNotFound: (404, "TARGET_NOT_FOUND"),
    .writeFailed: (500, "INTERNAL_ERROR"), .internal: (500, "INTERNAL_ERROR"),
    .upstreamTimeout: (504, "SOURCE_TIMEOUT"),
    .upstreamTransport: (502, "SOURCE_UNAVAILABLE"), .upstreamUpstreamStatus: (502, "SOURCE_UNAVAILABLE"),
    .upstreamMalformedJSON: (502, "SOURCE_UNAVAILABLE"), .upstreamInvalidShape: (502, "SOURCE_UNAVAILABLE"),
    .upstreamIncompatible: (502, "SOURCE_UNAVAILABLE"), .upstreamOverflow: (502, "SOURCE_UNAVAILABLE"),
    .upstreamDisabled: (502, "SOURCE_UNAVAILABLE"),
  ]

  @Test("The refusal table covers every reason with the server's status and code")
  func refusalTable() {
    #expect(MutationRouter.refusals.count == MutationRefusalReason.allCases.count)
    #expect(Self.expectedRefusals.count == MutationRefusalReason.allCases.count)
    for reason in MutationRefusalReason.allCases {
      let refusal = MutationRouter.refusals[reason]
      let expected = Self.expectedRefusals[reason]
      #expect(refusal?.status == expected?.0, "\(reason)")
      #expect(refusal?.code == expected?.1, "\(reason)")
    }
  }

  @Test("Every refused/failed mutation fixture agrees with the refusal table")
  func refusalTableMatchesFixtures() throws {
    let catalog = try S.catalog()
    let operations = Set(MockOperation.mutations.map(\.contractOperation))
    let entries = try catalog.entries().filter { entry in
      operations.contains(entry.operation) && entry.kind == .known(.error)
        && (entry.scenario.hasPrefix("refused-") || entry.scenario.hasPrefix("failed-"))
    }
    #expect(entries.count >= 20)
    for entry in entries {
      let envelope = try Self.object(try catalog.data(for: entry))
      let details = try #require(envelope["details"] as? [String: Any], "\(entry.path)")
      let reason = try #require(
        (details["reason"] as? String).flatMap(MutationRefusalReason.init(rawValue:)), "\(entry.path)")
      let refusal = try #require(MutationRouter.refusals[reason])
      #expect(refusal.status == entry.status, "\(entry.path)")
      #expect(refusal.code == envelope["code"] as? String, "\(entry.path)")
    }
  }

  // MARK: - Write mode

  @Test("MockWriteMode round-trips its CLI form")
  func writeModeArgument() {
    var modes: [MockWriteMode] = [.unsupported, .available, .denied(.proxy), .denied(.headerDropped)]
    modes += MutationRefusalReason.allCases.map { .denied(.refused($0)) }
    for mode in modes {
      #expect(MockWriteMode(argument: mode.description) == mode, "\(mode)")
    }
    #expect(MockWriteMode.denied(.headerDropped).description == "denied:header-dropped")
    #expect(MockWriteMode.denied(.refused(.capabilityFalse)).description == "denied:capability-false")
    for bad in ["", "denied", "denied:", "denied:nope", "Available", "available:x"] {
      #expect(MockWriteMode(argument: bad) == nil, "\(bad)")
    }
  }

  @Test("Mutation operations: names, contract operations, view, and the synthesized timeout/server-error")
  func mutationOperations() {
    let expected: [(String, MockOperation, ContractOperation)] = [
      ("mutation-ack", .acknowledge, .acknowledge),
      ("mutation-ack-remove", .removeAcknowledgement, .removeAcknowledgement),
      ("mutation-silence", .createSilence, .createSilence),
      ("mutation-silence-expire", .expireSilence, .expireSilence),
      ("follow", .follow, .follow),
      ("unfollow", .unfollow, .unfollow),
    ]
    for (name, operation, contract) in expected {
      #expect(MockOperation(argument: name) == operation)
      #expect(operation.description == name)
      #expect(operation.contractOperation == contract.rawValue)
      #expect(operation.view == nil)
      #expect(MockOperation(argument: name + ":x") == nil)
    }
    #expect(MockOperation.mutations == [.acknowledge, .removeAcknowledgement, .createSilence, .expireSilence])
    for operation in MockOperation.mutations {
      #expect(operation.isMutation && !operation.isPush)
      #expect(PushScenario.timeout.applies(to: operation))
      #expect(PushScenario.serverError.applies(to: operation))
      #expect(!PushScenario.pushNotConfigured.applies(to: operation))
    }
    #expect(MockOperation.follow.isPush && !MockOperation.follow.isMutation)
    #expect(PushScenario.pushNotConfigured.applies(to: .unfollow))
  }

  // MARK: - Loopback

  static func start(_ configuration: MockServer.Configuration) async throws -> MockServer {
    var configuration = configuration
    configuration.heartbeatInterval = .seconds(3600)
    return try await MockServer.start(configuration: configuration)
  }

  static func call(_ server: MockServer, headers: [String] = good, body: String = ackBody) async throws
    -> RawHTTPClient.Response
  {
    let client = try await RawHTTPClient.connect(port: server.port)
    defer { client.cancel() }
    let lines = ["POST /api/mutations/acks HTTP/1.1", "Host: 127.0.0.1"] + headers
      + ["Content-Length: \(body.utf8.count)", "Connection: close"]
    client.send(lines.joined(separator: "\r\n") + "\r\n\r\n" + body)
    return try await client.readResponse()
  }

  @Test("A 16 385-byte mutation body reaches the router's 413 body-too-large, not the parser's", .tags(.loopback))
  func oversizeBodyOverLoopback() async throws {
    #expect(MockServer.Configuration().maxBodyBytes == 17_408)
    #expect(MockServer.Configuration().writes == .unsupported)
    #expect(MockServer.Configuration().writeLatency == .zero)
    let server = try await Self.start(.init(pushCapability: true, writes: .available))
    defer { Task { await server.stop() } }
    let response = try await Self.call(server, body: Self.paddedAck(bytes: 16_385))
    #expect(response.status == 413)
    let envelope = try Self.object(response.body)
    #expect(envelope["code"] as? String == "INVALID_REQUEST")
    #expect((envelope["details"] as? [String: Any])?["reason"] as? String == "body-too-large")
    #expect(response.header("Cache-Control") == "private, no-store")
    #expect(server.requests.last?.status == 413)
    #expect(server.requests.last?.operation == .acknowledge)
  }

  @Test("Replay and the sequence persist across requests to a running server", .tags(.loopback))
  func replayOverLoopback() async throws {
    let server = try await Self.start(.init(pushCapability: true, writes: .available))
    defer { Task { await server.stop() } }
    let first = try await Self.call(server)
    #expect(first.status == 200)
    let again = try await Self.call(server)
    #expect(again.body == first.body)
    #expect(again.header("Idempotency-Replayed") == "true")
    let conflict = try await Self.call(server, body: #"{"fingerprint":"0000000000000002"}"#)
    #expect(conflict.status == 409)
    #expect(conflict.header("x-request-id") == "req_mock_3")
  }

  @Test("A write latency delays the response by at least that long", .tags(.loopback, .realTime))
  func latencyOverLoopback() async throws {
    let server = try await Self.start(
      .init(pushCapability: true, writes: .available, writeLatency: .milliseconds(300)))
    defer { Task { await server.stop() } }
    let clock = ContinuousClock()
    let start = clock.now
    let response = try await Self.call(server)
    #expect(response.status == 200)
    #expect(clock.now - start >= .milliseconds(300))
  }

  @Test("Mutation scenarios: timeout and server-error are synthesized; index scenarios load", .tags(.loopback))
  func mutationSelection() async throws {
    let server = try await Self.start(.init(pushCapability: true, writes: .available))
    defer { Task { await server.stop() } }
    try await server.select(scenario: "server-error", for: .acknowledge)
    #expect(try await Self.call(server).status == 500)
    try await server.select(scenario: "failed-alert-not-firing", for: .acknowledge)
    #expect(try await Self.call(server, headers: [Self.device, Self.json, "Idempotency-Key: key-00000002"]).status == 404)
    try await server.select(scenario: "timeout", for: .expireSilence)
    await #expect(throws: MockServerError.self) {
      try await server.select(scenario: "push-not-configured", for: .acknowledge)
    }
    await #expect(throws: MockServerError.self) { try await server.select(scenario: "nope", for: .acknowledge) }
  }
}
