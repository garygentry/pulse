import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import GlanceCore

@Suite struct WriteOutcomeMappingTests {
  // MARK: Reason mapping

  static func expected(for reason: MutationRefusalReason) -> WriteOutcome {
    switch reason {
    case .deviceUnauthorized, .untrustedIdentity, .capabilityFalse, .writePathDegraded: .refused(.server(reason))
    case .crossOrigin: .refused(.crossOrigin)
    case .alertNotFiring: .failed(.alertNotFiring)
    case .silenceGone: .failed(.silenceGone)
    case .idempotencyConflict: .failed(.conflict)
    case .invalidBody, .missingIdempotencyKey, .bodyTooLarge: .failed(.invalidRequest)
    case .upstreamTimeout: .failed(.upstreamTimeout)
    case .writeFailed, .internal, .entityNotFound, .staleProposal,
      .upstreamTransport, .upstreamUpstreamStatus, .upstreamMalformedJSON, .upstreamInvalidShape,
      .upstreamIncompatible, .upstreamOverflow, .upstreamDisabled:
      .failed(.handler)
    case .auditUnavailable, .clientNotPermitted: .failed(.server)
    }
  }

  @Test(arguments: MutationRefusalReason.allCases)
  func mapsReason(_ reason: MutationRefusalReason) {
    #expect(WriteOutcome.mapping(reason: reason) == Self.expected(for: reason))
  }

  @Test func reasonTableRowsAreExplicit() {
    #expect(WriteOutcome.mapping(reason: .deviceUnauthorized) == .refused(.server(.deviceUnauthorized)))
    #expect(WriteOutcome.mapping(reason: .untrustedIdentity) == .refused(.server(.untrustedIdentity)))
    #expect(WriteOutcome.mapping(reason: .capabilityFalse) == .refused(.server(.capabilityFalse)))
    #expect(WriteOutcome.mapping(reason: .writePathDegraded) == .refused(.server(.writePathDegraded)))
    #expect(WriteOutcome.mapping(reason: .crossOrigin) == .refused(.crossOrigin))
    #expect(WriteOutcome.mapping(reason: .idempotencyConflict) == .failed(.conflict))
    #expect(WriteOutcome.mapping(reason: .staleProposal) == .failed(.handler))
    #expect(MutationRefusalReason.allCases.count == 25)
  }

  @Test func unknownWireReasonIsServerFailure() {
    let resolved = OpenEnum<MutationRefusalReason>(rawValue: "future-value").resolved
    #expect(resolved == .internal)
    // An unknown reason is not taken for the server's own `internal`, which is a finished write.
    #expect(WriteOutcome.mapping(reason: .internal) == .failed(.handler))
    #expect(WriteOutcome(Self.server(403, reason: "future-value")) == .failed(.server))
  }

  // MARK: PulseError mapping

  static func server(_ status: Int, reason: String?) -> PulseError {
    .server(status: status, code: OpenEnum(rawValue: "FORBIDDEN"), message: "no", retryAfter: nil, reason: reason)
  }

  struct ErrorCase: Sendable, CustomTestStringConvertible {
    let error: PulseError
    let expected: WriteOutcome
    var testDescription: String { "\(error) → \(expected)" }
  }

  static let decoding = DecodingDiagnostics(operation: .overview, codingPath: "", kind: "dataCorrupted")

  static let errorCases: [ErrorCase] =
    [UnreachableCause.noRoute, .dns, .refused, .lost, .offline].map { ErrorCase(error: .unreachable($0), expected: .unreachable) }
    + [
      ErrorCase(error: .timeout, expected: .timedOut),
      ErrorCase(error: .cancelled, expected: .timedOut),
      ErrorCase(error: .certificateUntrusted, expected: .unreachable),
      ErrorCase(error: .nonPulse(.unauthorized(status: 401)), expected: .refused(.proxy)),
      ErrorCase(error: .nonPulse(.unauthorized(status: 403)), expected: .refused(.proxy)),
      ErrorCase(error: .nonPulse(.redirect(status: 302)), expected: .refused(.proxy)),
      ErrorCase(error: .nonPulse(.notJSON(contentType: "text/html")), expected: .failed(.server)),
      ErrorCase(error: .nonPulse(.notJSON(contentType: nil)), expected: .failed(.server)),
      ErrorCase(error: .notReady, expected: .failed(.server)),
      ErrorCase(error: .bundle(kind: OpenEnum(rawValue: "missing"), message: "no bundle"), expected: .failed(.server)),
      ErrorCase(error: .decoding(decoding), expected: .failed(.server)),
      ErrorCase(error: .incompatible(.serverTooOld), expected: .failed(.server)),
      ErrorCase(error: .incompatible(.clientTooOld), expected: .failed(.server)),
      ErrorCase(error: server(401, reason: "device-unauthorized"), expected: .refused(.server(.deviceUnauthorized))),
      ErrorCase(error: server(403, reason: "cross-origin"), expected: .refused(.crossOrigin)),
      ErrorCase(error: server(409, reason: "alert-not-firing"), expected: .failed(.alertNotFiring)),
      ErrorCase(error: server(404, reason: nil), expected: .failed(.server)),
      ErrorCase(error: server(500, reason: "future-value"), expected: .failed(.server)),
    ]
    + MutationRefusalReason.allCases.map { ErrorCase(error: server(403, reason: $0.rawValue), expected: expected(for: $0)) }

  @Test(arguments: errorCases)
  func mapsError(_ c: ErrorCase) {
    #expect(WriteOutcome(c.error) == c.expected)
  }

  // MARK: Hint effect

  @Test func hintEffect() {
    for reason in MutationRefusalReason.allCases {
      #expect(WriteOutcome.refused(.server(reason)).hintEffect == .refused(reason))
    }
    #expect(WriteOutcome.refused(.crossOrigin).hintEffect == .crossOrigin)
    #expect(WriteOutcome.refused(.proxy).hintEffect == .proxyRefused)
    let noEffect: [WriteOutcome] = Self.allOutcomes.filter { if case .refused = $0 { false } else { true } }
    #expect(!noEffect.isEmpty)
    for outcome in noEffect { #expect(outcome.hintEffect == nil, "\(outcome)") }
  }

  // MARK: Copy keys

  static let snapshot = AlertSnapshotAfterWrite(alert: nil, silences: [], readAt: Date(timeIntervalSince1970: 0))

  static let allOutcomes: [WriteOutcome] =
    [.applied(nil), .applied(snapshot), .alreadyInFlight, .timedOut, .unreachable,
     .refused(.crossOrigin), .refused(.proxy)]
    + MutationRefusalReason.allCases.map { .refused(.server($0)) }
    + [.notPermitted(.noDevice), .notPermitted(.pushOff), .notPermitted(.notPushServer),
       .notPermitted(.unavailable(.proxyRefused)), .notPermitted(.unavailable(.notPushServer)),
       .notPermitted(.unavailable(.refused(.capabilityFalse)))]
    + [MutationFailureReason.alertNotFiring, .silenceGone, .conflict, .invalidRequest, .handler, .upstreamTimeout, .server].map { .failed($0) }
    + MutationValidator.Rule.allCases.map { .invalid($0) }

  @Test func copyKeys() {
    #expect(WriteOutcome.applied(nil).copyKey == .applied)
    #expect(WriteOutcome.alreadyInFlight.copyKey == .alreadyInFlight)
    #expect(WriteOutcome.timedOut.copyKey == .timedOut)
    #expect(WriteOutcome.unreachable.copyKey == .unreachable)
    #expect(WriteOutcome.refused(.server(.deviceUnauthorized)).copyKey == .refusedDeviceUnauthorized)
    #expect(WriteOutcome.refused(.server(.untrustedIdentity)).copyKey == .refusedUntrustedIdentity)
    #expect(WriteOutcome.refused(.server(.capabilityFalse)).copyKey == .refusedUnavailable)
    #expect(WriteOutcome.refused(.server(.writePathDegraded)).copyKey == .refusedUnavailable)
    #expect(WriteOutcome.refused(.server(.internal)).copyKey == .refusedUnavailable)
    #expect(WriteOutcome.refused(.crossOrigin).copyKey == .refusedCrossOrigin)
    #expect(WriteOutcome.refused(.proxy).copyKey == .refusedProxy)
    #expect(WriteOutcome.failed(.alertNotFiring).copyKey == .failedAlertNotFiring)
    #expect(WriteOutcome.failed(.silenceGone).copyKey == .failedSilenceGone)
    #expect(WriteOutcome.failed(.conflict).copyKey == .failedConflict)
    #expect(WriteOutcome.failed(.invalidRequest).copyKey == .failedInvalidRequest)
    #expect(WriteOutcome.failed(.server).copyKey == .failedServer)
    #expect(WriteOutcome.failed(.handler).copyKey == .failedServer)
    #expect(WriteOutcome.failed(.upstreamTimeout).copyKey == .failedUpstreamTimeout)
    #expect(WriteOutcome.invalid(.noteTooLong).copyKey == .invalid)
    #expect(WriteOutcome.notPermitted(.noDevice).copyKey == .notPermittedPairing)
    #expect(WriteOutcome.notPermitted(.pushOff).copyKey == .notPermittedPairing)
    #expect(WriteOutcome.notPermitted(.notPushServer).copyKey == .notPermittedPairing)
    #expect(WriteOutcome.notPermitted(.unavailable(.proxyRefused)).copyKey == .notPermittedUnavailable)
    #expect(WriteOutcome.notPermitted(.unavailable(.notPushServer)).copyKey == .notPermittedUnavailable)
  }

  @Test func everyCopyKeyIsReachable() {
    #expect(Set(Self.allOutcomes.map(\.copyKey)) == Set(WriteOutcomeCopyKey.allCases))
  }

  @Test func onlySuccessAndInFlightNeedNoReport() {
    for outcome in Self.allOutcomes {
      switch outcome {
      case .applied, .alreadyInFlight: #expect(!outcome.mustBeReported, "\(outcome)")
      default: #expect(outcome.mustBeReported, "\(outcome)")
      }
    }
  }

  // MARK: Source scan

  /// The three tables are total switches with no `default:` arm, so a new case is a compile error, not a silent guess.
  @Test(arguments: [
    "public init(_ error: PulseError)",
    "public static func mapping(reason: MutationRefusalReason)",
    "public var copyKey: WriteOutcomeCopyKey",
  ])
  func switchHasNoDefault(_ signature: String) throws {
    let text = try SourceTree.read("Packages/PulseKit/Sources/GlanceCore/WriteOutcome.swift")
    let start = try #require(text.range(of: signature))
    let rest = text[start.upperBound...]
    let end = try #require(rest.range(of: "\n  }\n"))
    let body = rest[..<end.lowerBound]
    #expect(body.contains("switch "))
    #expect(!body.contains("default"))
  }

  // MARK: Retry key

  /// The reasons the server stores under the key and answers a repeat with. The web client keeps the same list.
  static let storedReasons: Set<MutationRefusalReason> = [
    .alertNotFiring, .silenceGone, .entityNotFound, .staleProposal, .writeFailed, .internal, .idempotencyConflict,
    .upstreamTimeout, .upstreamTransport, .upstreamUpstreamStatus, .upstreamMalformedJSON, .upstreamInvalidShape,
    .upstreamIncompatible, .upstreamOverflow, .upstreamDisabled,
  ]

  @Test(arguments: MutationRefusalReason.allCases)
  func freshKeyExactlyAfterAStoredReason(_ reason: MutationRefusalReason) {
    let outcome = WriteOutcome(Self.server(500, reason: reason.rawValue))
    #expect(outcome.isStoredByServer == Self.storedReasons.contains(reason))
    let key = IdempotencyKey.make()
    #expect((outcome.retryKey(sent: key) != key) == Self.storedReasons.contains(reason))
  }

  @Test func unknownResultKeepsTheKey() {
    let key = IdempotencyKey.make()
    for error: PulseError in [.timeout, .cancelled, .unreachable(.offline), .nonPulse(.notJSON(contentType: nil)),
                              Self.server(500, reason: nil), Self.server(500, reason: "future-value")] {
      #expect(WriteOutcome(error).retryKey(sent: key) == key, "\(error)")
    }
  }
}
