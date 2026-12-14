import Foundation
import Testing
import PulseTestSupport
import PulseMock
@testable import PulseKit

/// The four mutation calls of `PulseClient` against `StubURLProtocol` hosts, driven by the contract fixtures.
@Suite("PulseClient mutation calls", .timeLimit(.minutes(1)))
struct MutationClientTests {
  static let key = IdempotencyKey(validating: String(repeating: "0", count: 32))!
  static let fingerprint = "0000000000000001"
  static let silence = CreateSilenceBody(
    fingerprint: fingerprint, matchers: [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")],
    endsAt: "2026-01-01T01:00:00.000Z", rationale: "Example ok")

  /// The four operations and their fixture groups.
  static let groups: [(ContractOperation, String)] = [
    (.acknowledge, "mutations-ack"), (.removeAcknowledgement, "mutations-ack-remove"),
    (.createSilence, "mutations-silence"), (.expireSilence, "mutations-silence-expire"),
  ]

  static func entry(_ op: ContractOperation, scenario: String) throws -> FixtureEntry {
    try #require(try ContractFixtures.entries().first { $0.contractOperation == op && $0.scenario == scenario })
  }

  static func data(_ entry: FixtureEntry) throws -> Data { try FixtureCatalog.locate().data(for: entry) }

  /// Runs the call for `op` with valid inputs and discards the result.
  static func call(_ op: ContractOperation, on client: PulseClient) async throws(PulseError) {
    switch op {
    case .acknowledge:
      _ = try await client.acknowledge(fingerprint: fingerprint, note: "Example note", key: key,
                                       credential: TestCredential.a, timeout: .seconds(5))
    case .removeAcknowledgement:
      _ = try await client.removeAcknowledgement(fingerprint: fingerprint, key: key, credential: TestCredential.a,
                                                 timeout: .seconds(5))
    case .createSilence:
      _ = try await client.createSilence(silence, key: key, credential: TestCredential.a, timeout: .seconds(5))
    default:
      _ = try await client.expireSilence(id: "silence-0001", rationale: nil, key: key, credential: TestCredential.a,
                                         timeout: .seconds(5))
    }
  }

  static func json(_ data: Data?) throws -> NSDictionary {
    let data = try #require(data)
    return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
  }

  // MARK: Success

  @Test("acknowledge decodes the succeeded fixture and sends the body, key and device header")
  func acknowledgeSucceeded() async throws {
    let entry = try Self.entry(.acknowledge, scenario: "succeeded")
    let data = try Self.data(entry)
    let stub = StubClient([.json(try #require(entry.status), data)])
    let result = try await stub.client.acknowledge(fingerprint: Self.fingerprint, note: "Example note", key: Self.key,
                                                   credential: TestCredential.a, timeout: .seconds(5))
    let expected = try JSONDecoder().decode(MutationSuccess<SetAckResult>.self, from: data).result
    #expect(result == expected)
    #expect(stub.host.requests.count == 1)
    let r = try #require(stub.host.requests.first)
    #expect(r.method == "POST")
    #expect(r.url.path == "/api/mutations/acks")
    #expect(try Self.json(r.body) == ["fingerprint": Self.fingerprint, "note": "Example note"] as NSDictionary)
    #expect(r.header("Idempotency-Key") == Self.key.rawValue)
    #expect(r.header("X-Pulse-Device") == TestCredential.a.revealForAuthorization())
    #expect(r.header("Authorization") == nil)
  }

  @Test("removeAcknowledgement decodes the succeeded fixture")
  func removeSucceeded() async throws {
    let entry = try Self.entry(.removeAcknowledgement, scenario: "succeeded")
    let data = try Self.data(entry)
    let stub = StubClient([.json(try #require(entry.status), data)])
    let result = try await stub.client.removeAcknowledgement(fingerprint: Self.fingerprint, key: Self.key,
                                                             credential: TestCredential.a, timeout: .seconds(5))
    #expect(result == (try JSONDecoder().decode(MutationSuccess<RemoveAckResult>.self, from: data).result))
    let r = try #require(stub.host.requests.first)
    #expect(r.url.path == "/api/mutations/acks/remove")
    #expect(try Self.json(r.body) == ["fingerprint": Self.fingerprint] as NSDictionary)
  }

  @Test("createSilence decodes the 201 succeeded fixture")
  func createSucceeded() async throws {
    let entry = try Self.entry(.createSilence, scenario: "succeeded")
    #expect(entry.status == 201)
    let data = try Self.data(entry)
    let stub = StubClient([.json(try #require(entry.status), data)])
    let result = try await stub.client.createSilence(Self.silence, key: Self.key, credential: TestCredential.a,
                                                     timeout: .seconds(5))
    #expect(result == (try JSONDecoder().decode(MutationSuccess<CreateSilenceResult>.self, from: data).result))
    let r = try #require(stub.host.requests.first)
    #expect(r.url.path == "/api/mutations/silences")
    #expect(try JSONDecoder().decode(CreateSilenceBody.self, from: try #require(r.body)) == Self.silence)
  }

  @Test("expireSilence decodes the succeeded fixture and sends silenceId")
  func expireSucceeded() async throws {
    let entry = try Self.entry(.expireSilence, scenario: "succeeded")
    let data = try Self.data(entry)
    let stub = StubClient([.json(try #require(entry.status), data)])
    let result = try await stub.client.expireSilence(id: "silence-0001", rationale: "Example ok", key: Self.key,
                                                     credential: TestCredential.a, timeout: .seconds(5))
    #expect(result == (try JSONDecoder().decode(MutationSuccess<ExpireSilenceResult>.self, from: data).result))
    let r = try #require(stub.host.requests.first)
    #expect(r.url.path == "/api/mutations/silences/expire")
    #expect(try Self.json(r.body) == ["silenceId": "silence-0001", "rationale": "Example ok"] as NSDictionary)
  }

  @Test("A replayed answer (Idempotency-Replayed: true) is a normal success", arguments: groups.map(\.0))
  func replayed(_ op: ContractOperation) async throws {
    let entry = try Self.entry(op, scenario: "replayed")
    let stub = StubClient([.json(try #require(entry.status), try Self.data(entry),
                                 headers: ["Idempotency-Replayed": "true"])])
    try await Self.call(op, on: stub.client)
    #expect(stub.host.requests.count == 1)
  }

  // MARK: Outcome mismatch

  @Test("An outcome other than succeeded is .decoding(outcome, unexpectedOutcome)", arguments: groups.map(\.0))
  func outcomeMismatch(_ op: ContractOperation) async throws {
    let entry = try Self.entry(op, scenario: "succeeded")
    var object = try #require(try JSONSerialization.jsonObject(with: try Self.data(entry)) as? [String: Any])
    object["outcome"] = "future-outcome"
    let stub = StubClient([.json(try #require(entry.status), try ClientTestSupport.serialise(object))])
    let expected = PulseError.decoding(DecodingDiagnostics(operation: op, codingPath: "outcome",
                                                           kind: "unexpectedOutcome"))
    await #expect(throws: expected) { try await Self.call(op, on: stub.client) }
    #expect(stub.host.requests.count == 1)
  }

  // MARK: Rejected before sending

  @Test("An invalid id throws the synthesised 400 invalid-body and sends nothing",
        arguments: ["", String(repeating: "a", count: MutationLimits.idMaxBytes + 1), "abc\u{7}"])
  func invalidID(_ id: String) async throws {
    let stub = StubClient([])
    let client = stub.client
    let expected = PulseError.server(status: 400, code: .known(.invalidRequest), message: "", retryAfter: nil,
                                     reason: "invalid-body")
    await #expect(throws: expected) {
      _ = try await client.acknowledge(fingerprint: id, note: nil, key: Self.key, credential: TestCredential.a,
                                       timeout: .seconds(5))
    }
    await #expect(throws: expected) {
      _ = try await client.removeAcknowledgement(fingerprint: id, key: Self.key, credential: TestCredential.a,
                                                 timeout: .seconds(5))
    }
    let body = CreateSilenceBody(fingerprint: id, matchers: Self.silence.matchers, endsAt: Self.silence.endsAt,
                                 rationale: Self.silence.rationale)
    await #expect(throws: expected) {
      _ = try await client.createSilence(body, key: Self.key, credential: TestCredential.a, timeout: .seconds(5))
    }
    await #expect(throws: expected) {
      _ = try await client.expireSilence(id: id, rationale: nil, key: Self.key, credential: TestCredential.a,
                                         timeout: .seconds(5))
    }
    #expect(MutationRefusalReason(expected) == .invalidBody)
    #expect(stub.host.requests.isEmpty)
    #expect(stub.host.unscriptedRequestCount == 0)
  }

  @Test("A silence body of 16 385 bytes throws 413 body-too-large and sends nothing")
  func oversizedSilence() async throws {
    let stub = StubClient([.json(201, try Self.data(try Self.entry(.createSilence, scenario: "succeeded")))])
    let empty = CreateSilenceBody(fingerprint: Self.fingerprint, matchers: Self.silence.matchers,
                                  endsAt: Self.silence.endsAt, rationale: "")
    let baseSize = PushRequestEncoding.size(of: empty)
    let body = CreateSilenceBody(fingerprint: Self.fingerprint, matchers: Self.silence.matchers,
                                 endsAt: Self.silence.endsAt,
                                 rationale: String(repeating: "a", count: MutationLimits.bodyBytes + 1 - baseSize))
    #expect(PushRequestEncoding.size(of: body) == 16_385)
    let client = stub.client
    let expected = PulseError.server(status: 413, code: .known(.invalidRequest), message: "", retryAfter: nil,
                                     reason: "body-too-large")
    await #expect(throws: expected) {
      try await PulseClient.$oversizedBodyHook.withValue({}) {
        _ = try await client.createSilence(body, key: Self.key, credential: TestCredential.a, timeout: .seconds(5))
      }
    }
    #expect(MutationRefusalReason(expected) == .bodyTooLarge)
    #expect(stub.host.requests.isEmpty)
    #expect(stub.host.unscriptedRequestCount == 0)
  }

  // MARK: Refusals

  @Test("Every refusal fixture is .server with its status, code and reason", arguments: groups.map(\.0))
  func refusals(_ op: ContractOperation) async throws {
    let entries = try ContractFixtures.entries().filter {
      $0.contractOperation == op && $0.kind.known == .error && !$0.scenario.hasPrefix(UnknownEnumProbe.prefix)
    }
    #expect(!entries.isEmpty)
    for entry in entries {
      let data = try Self.data(entry)
      let envelope = try JSONDecoder().decode(ErrorEnvelope.self, from: data)
      let object = try Self.json(data)
      let reason = try #require((object["details"] as? NSDictionary)?["reason"] as? String, "\(entry.description)")
      let status = try #require(entry.status)
      let stub = StubClient([.json(status, data)])
      let expected = PulseError.server(status: status, code: envelope.code, message: envelope.message,
                                       retryAfter: nil, reason: reason)
      await #expect(throws: expected, "\(entry.description)") { try await Self.call(op, on: stub.client) }
      #expect(MutationRefusalReason(expected)?.rawValue == reason, "\(entry.description)")
      #expect(stub.host.requests.count == 1, "\(entry.description)")
    }
  }

  // MARK: Transport

  @Test("No retry: one request, the second step left unconsumed", arguments: groups.map(\.0))
  func noRetry(_ op: ContractOperation) async throws {
    let entry = try Self.entry(op, scenario: "succeeded")
    let stub = StubClient([.fail(.networkConnectionLost), .json(try #require(entry.status), try Self.data(entry))])
    await #expect(throws: PulseError.unreachable(.lost)) { try await Self.call(op, on: stub.client) }
    #expect(stub.host.requests.count == 1)
  }

  @Test("A 401 without an envelope is .nonPulse(.unauthorized)")
  func unauthorizedHTML() async throws {
    let stub = StubClient([.respond(status: 401, headers: ["Content-Type": "text/html"],
                                    body: Data("<html></html>".utf8))])
    await #expect(throws: PulseError.nonPulse(.unauthorized(status: 401))) {
      try await Self.call(.acknowledge, on: stub.client)
    }
  }
}
