import Foundation
import OSLog
import Testing
import PulseTestSupport
@testable import PulseKit

/// Reads this process's own log store, which is global state, so the suite is serialised. Each case provokes an
/// error whose `error=` name (or operation and kind) no other suite produces, so parallel suites cannot add
/// matching entries.
@Suite("PulseClient logs each classified error once", .serialized, .timeLimit(.minutes(1)))
struct PulseClientLoggingTests {
  /// `client` category entries written since `start`.
  static func clientEntries(since start: Date) throws -> [OSLogEntryLog] {
    let store = try OSLogStore(scope: .currentProcessIdentifier)
    return try store.getEntries(at: store.position(date: start))
      .compactMap { $0 as? OSLogEntryLog }
      .filter { $0.category == LogCategory.client.rawValue }
  }

  /// The entry's text as an unprivileged reader sees it: literal parts and public arguments, with every
  /// `private` argument replaced by `<private>`. The process's own store may return private values in clear (it
  /// does on the simulator), so `composedMessage` alone cannot show what was public.
  static func publicText(_ entry: OSLogEntryLog) -> String {
    entry.components.map { c in
      // Only an explicit `{public}` placeholder is public; os_log treats everything else as private.
      let value = c.placeholder.isEmpty ? ""
        : c.placeholder.contains("{public}") ? (c.argumentStringValue ?? c.argumentNumberValue?.stringValue ?? "")
        : "<private>"
      return c.formatSubstring + value
    }.joined()
  }

  /// Waits until at least one entry matches, then returns every match.
  static func matching(since start: Date, _ predicate: @escaping @Sendable (OSLogEntryLog) -> Bool)
    async throws -> [OSLogEntryLog] {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(5)
    var found: [OSLogEntryLog] = []
    repeat {
      found = try clientEntries(since: start).filter(predicate)
      if !found.isEmpty { break }
      try await Task.sleep(for: .milliseconds(50))
    } while clock.now < deadline
    return found
  }

  @Test("A server error is logged once at error level, with the message and host private")
  func serverError() async throws {
    let start = Date().addingTimeInterval(-1)
    let body = try ContractFixtures.data("fixtures/errors/internal-error.json")
    let stub = StubClient([.json(599, body)])
    await #expect(throws: PulseError.self) { try await stub.client.alerts() }

    let entries = try await Self.matching(since: start) { $0.composedMessage.contains("error=server.599.INTERNAL_ERROR") }
    #expect(entries.count == 1)
    let entry = try #require(entries.first)
    #expect(entry.level == .error)
    #expect(entry.composedMessage.hasPrefix("client.error op=GET /api/alerts"))
    #expect(!Self.publicText(entry).contains(stub.host.name))
    #expect(!Self.publicText(entry).contains("unexpected server error"))
    #expect(Self.publicText(entry).contains("error=server.599.INTERNAL_ERROR message=<private> host=<private>"))
  }

  @Test("A non-Pulse response is logged once with the host private")
  func nonPulse() async throws {
    let start = Date().addingTimeInterval(-1)
    let stub = StubClient([.respond(status: 200, headers: ["Content-Type": "text/x-logging-probe"], body: Data("x".utf8))])
    await #expect(throws: PulseError.self) { try await stub.client.timeline() }

    let entries = try await Self.matching(since: start) {
      $0.composedMessage.contains("error=nonPulse.notJSON.text/x-logging-probe")
    }
    #expect(entries.count == 1)
    #expect(entries.allSatisfy { !Self.publicText($0).contains(stub.host.name) })
  }

  @Test("A decoding failure is logged once as decode.failure with public diagnostics")
  func decodingFailure() async throws {
    let start = Date().addingTimeInterval(-1)
    let stub = StubClient([.json(200, Data(#"{"secret":"pulse-logging-probe-value"}"#.utf8))])
    await #expect(throws: PulseError.self) { try await stub.client.checkHistory(endpoint: "probe", range: nil) }

    let entries = try await Self.matching(since: start) {
      $0.composedMessage.hasPrefix("decode.failure op=GET /api/history/checks/:endpoint")
    }
    #expect(entries.count == 1)
    let entry = try #require(entries.first)
    #expect(entry.level == .error)
    #expect(entry.composedMessage.contains("kind="))
    #expect(!Self.publicText(entry).contains(stub.host.name))
    #expect(!Self.publicText(entry).contains("pulse-logging-probe-value"))
  }

  @Test("Cancellation is never logged at error level")
  func cancellationNotAnError() async throws {
    let start = Date().addingTimeInterval(-1)
    let stub = StubClient([.json(200, Data("{}".utf8))])
    await stub.client.invalidate()
    await #expect(throws: PulseError.cancelled) { try await stub.client.estateHistory(.known(.engineDiskUsage), range: nil) }
    // Positive control: a later call that does log. Once its entry is readable, anything the cancelled call
    // logged before it is readable too, so the absence check below cannot race log delivery.
    let control = StubClient([.json(598, try ContractFixtures.data("fixtures/errors/internal-error.json"))])
    await #expect(throws: PulseError.self) { try await control.client.alerts() }
    let marker = "error=server.598.INTERNAL_ERROR"
    let controlEntries = try await Self.matching(since: start) { $0.composedMessage.contains(marker) }
    try #require(!controlEntries.isEmpty, "the control call's error entry never appeared")

    let entries = try Self.clientEntries(since: start)
    let controlIndex = try #require(entries.firstIndex { $0.composedMessage.contains(marker) })
    let errors = entries[..<controlIndex].filter {
      $0.level == .error && ($0.composedMessage.contains("client.cancelled") || $0.composedMessage.contains("error=cancelled"))
    }
    #expect(errors.isEmpty)
  }

  @Test("A refused transport logs a fault without the host in public text")
  func transportRefused() async throws {
    let start = Date().addingTimeInterval(-1)
    let stub = StubClient([], scheme: "http")
    let entries = try await Self.matching(since: start) {
      $0.composedMessage.hasPrefix("client.transport_refused scheme=http")
    }
    #expect(!entries.isEmpty)
    #expect(entries.allSatisfy { $0.level == .fault })
    #expect(entries.allSatisfy { !Self.publicText($0).contains(stub.host.name) })
  }

  @Test("Push calls never log the pairing token, the credential or the APNs hex")
  func pushSecretsNeverLogged() async throws {
    let start = Date().addingTimeInterval(-1)
    let token = "PulseLogProbeTokenQ_Z9"
    let apnsToken = Data(repeating: 0xAB, count: 32)
    let apnsHex = String(repeating: "ab", count: 32)
    let credential = TestCredential.b
    let refused = try ContractFixtures.data("fixtures/push-pairing/pairing-refused.json")
    let unauthorized = try ContractFixtures.data("fixtures/push-device/unauthorized.json")
    let mismatch = Data(#"{"credential":"pulse-logging-probe-credential","deviceId":"dev_AAAAAAAAAAI"}"#.utf8)
    let redeem = try PairingRedeemRequest(validatingToken: token, displayName: "Example iPhone")
    let register = try DeviceRegistrationRequest(apnsToken: apnsToken, environment: .sandbox, preferences: .defaults)

    let stub = StubClient([.json(403, refused), .json(401, unauthorized), .json(401, unauthorized), .json(201, mismatch)])
    await #expect(throws: PulseError.self) { try await stub.client.redeemPairing(redeem) }
    await #expect(throws: PulseError.self) { try await stub.client.putDevice(register, credential: credential) }
    await #expect(throws: PulseError.self) { try await stub.client.deleteDevice(credential: credential) }
    await #expect(throws: PulseError.self) { try await stub.client.redeemPairing(redeem) }
    #expect(stub.host.requests.count == 4)

    // Wait for each call's single entry (the last one written makes every earlier one readable).
    let refusal = try await Self.matching(since: start) {
      $0.composedMessage.hasPrefix("client.error op=POST /api/push/pairings/redeem error=server.403.PAIRING_REFUSED")
    }
    let put = try await Self.matching(since: start) {
      $0.composedMessage.hasPrefix("client.error op=PUT /api/push/device error=server.401.UNAUTHORIZED")
    }
    let delete = try await Self.matching(since: start) {
      $0.composedMessage.hasPrefix("client.error op=DELETE /api/push/device error=server.401.UNAUTHORIZED")
    }
    let pattern = try await Self.matching(since: start) {
      $0.composedMessage.hasPrefix("decode.failure op=POST /api/push/pairings/redeem") &&
        $0.composedMessage.contains("kind=patternMismatch")
    }
    // PushClientTests provoke the same error names in parallel, so "once" is checked on this stub's host where the
    // process store returns private arguments in clear; elsewhere only presence is checked.
    for group in [refusal, put, delete, pattern] {
      #expect(!group.isEmpty)
      let own = group.filter { $0.composedMessage.contains(stub.host.name) }
      if !own.isEmpty { #expect(own.count == 1) }
    }

    let secrets = [token, credential.revealForAuthorization(), apnsHex, "pulse-logging-probe-credential"]
    let entries = try Self.clientEntries(since: start)
    #expect(!entries.isEmpty)
    for entry in entries {
      for secret in secrets {
        #expect(!entry.composedMessage.contains(secret))
      }
    }
  }

  @Test("A mutation refusal and an outcome mismatch are each logged exactly once")
  func mutationErrorsLoggedOnce() async throws {
    let start = Date().addingTimeInterval(-1)
    let key = IdempotencyKey(validating: String(repeating: "0", count: 32))!
    let refusal = Data(#"{"code":"INTERNAL_ERROR","details":{"reason":"pulse-log-probe-reason"},"message":"x"}"#.utf8)
    let mismatch = Data(#"{"outcome":"pulse-log-probe-outcome","requestId":"r","result":{"silenceId":"s-1"}}"#.utf8)
    let stub = StubClient([.json(597, refusal), .json(200, mismatch)])
    await #expect(throws: PulseError.self) {
      _ = try await stub.client.acknowledge(fingerprint: "0000000000000001", note: nil, key: key,
                                            credential: TestCredential.a, timeout: .seconds(5))
    }
    await #expect(throws: PulseError.decoding(DecodingDiagnostics(operation: .expireSilence, codingPath: "outcome",
                                                                  kind: "unexpectedOutcome"))) {
      _ = try await stub.client.expireSilence(id: "s-1", rationale: nil, key: key, credential: TestCredential.a,
                                              timeout: .seconds(5))
    }
    #expect(stub.host.requests.count == 2)

    let refused = try await Self.matching(since: start) {
      $0.composedMessage.contains("error=server.597.INTERNAL_ERROR.pulse-log-probe-reason")
    }
    #expect(refused.count == 1)
    #expect(refused.first?.composedMessage.hasPrefix("client.error op=POST /api/mutations/acks ") == true)
    let outcome = try await Self.matching(since: start) {
      $0.composedMessage.hasPrefix("decode.failure op=POST /api/mutations/silences/expire path=outcome") &&
        $0.composedMessage.contains("kind=unexpectedOutcome")
    }
    // MutationClientTests provoke the same outcome entry in parallel, so "once" is checked on this stub's host.
    #expect(!outcome.isEmpty)
    let own = outcome.filter { $0.composedMessage.contains(stub.host.name) }
    if !own.isEmpty { #expect(own.count == 1) }
  }

  @Test("Mutation and follow calls never log the credential, the key, an activity token or a note")
  func mutationSecretsNeverLogged() async throws {
    let start = Date().addingTimeInterval(-1)
    let key = IdempotencyKey(validating: "PulseLogProbeKey_0123456789abcde")!
    let note = "pulse-logging-probe-note"
    let rationale = "pulse-logging-probe-rationale"
    let token = String(repeating: "0", count: 56) + "abcdef12"
    let credential = TestCredential.b
    let refusal = Data(#"{"code":"INTERNAL_ERROR","details":{"reason":"pulse-log-probe-secret"},"message":"x"}"#.utf8)
    let unauthorized = Data(#"{"code":"UNAUTHORIZED","message":"Missing or invalid credential."}"#.utf8)
    let silence = CreateSilenceBody(fingerprint: "0000000000000001",
                                    matchers: [SilenceMatcherInput(name: "alertname", value: "ExampleHostDown")],
                                    endsAt: "2026-01-01T01:00:00.000Z", rationale: rationale)

    let stub = StubClient([.json(596, refusal), .json(596, refusal), .json(596, refusal), .json(596, refusal),
                           .json(401, unauthorized), .json(401, unauthorized), .json(596, refusal)])
    await #expect(throws: PulseError.self) {
      _ = try await stub.client.acknowledge(fingerprint: "0000000000000001", note: note, key: key,
                                            credential: credential, timeout: .seconds(5))
    }
    await #expect(throws: PulseError.self) {
      _ = try await stub.client.removeAcknowledgement(fingerprint: "0000000000000001", key: key,
                                                      credential: credential, timeout: .seconds(5))
    }
    await #expect(throws: PulseError.self) {
      _ = try await stub.client.createSilence(silence, key: key, credential: credential, timeout: .seconds(5))
    }
    await #expect(throws: PulseError.self) {
      _ = try await stub.client.expireSilence(id: "s-1", rationale: rationale, key: key, credential: credential,
                                              timeout: .seconds(5))
    }
    await #expect(throws: PulseError.self) {
      _ = try await stub.client.follow(fingerprint: "0000000000000001", activityToken: token, startedAt: Date(),
                                       credential: credential)
    }
    await #expect(throws: PulseError.self) {
      try await stub.client.unfollow(fingerprint: "0000000000000001", credential: credential)
    }
    _ = try? await stub.client.session(credential: credential)
    // A rejected token is never sent, and its synthesised refusal is logged without it.
    await #expect(throws: PulseError.self) {
      _ = try await stub.client.follow(fingerprint: "0000000000000001", activityToken: token.uppercased(),
                                       startedAt: Date(), credential: credential)
    }

    // The last mutation-call entry makes every earlier one readable.
    let entries = try await Self.matching(since: start) {
      $0.composedMessage.contains("error=server.596.INTERNAL_ERROR.pulse-log-probe-secret")
    }
    #expect(entries.count >= 4)
    let secrets = [credential.revealForAuthorization(), key.rawValue, token, token.uppercased(), note, rationale]
    let all = try Self.clientEntries(since: start)
    for entry in all {
      for secret in secrets {
        #expect(!entry.composedMessage.contains(secret))
      }
    }
  }
}
