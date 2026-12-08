import Foundation
import NotificationsCore
import PulseKit
import Testing

// MARK: - Shared rows

/// Builders and the case-name guard shared by the refusal suites.
enum RefusalRows {
  /// Every `PulseError` case name. `caseName(_:)` is an exhaustive switch, so a new case fails to compile there and
  /// must be added here, which then fails the completeness guards until a row covers it.
  static let allCaseNames: Set<String> = [
    "unreachable", "timeout", "certificateUntrusted", "nonPulse", "notReady", "server", "bundle", "decoding",
    "incompatible", "cancelled",
  ]

  static func caseName(_ error: PulseError) -> String {
    switch error {
    case .unreachable: "unreachable"
    case .timeout: "timeout"
    case .certificateUntrusted: "certificateUntrusted"
    case .nonPulse: "nonPulse"
    case .notReady: "notReady"
    case .server: "server"
    case .bundle: "bundle"
    case .decoding: "decoding"
    case .incompatible: "incompatible"
    case .cancelled: "cancelled"
    }
  }

  static let allUnreachableCauses: [UnreachableCause] = [.noRoute, .dns, .refused, .lost, .offline]
  static let allNonPulseCauses: [NonPulseCause] = [
    .redirect(status: 302), .unauthorized(status: 401), .unauthorized(status: 403), .notJSON(contentType: "text/html"),
    .notJSON(contentType: nil),
  ]

  /// The contract status for each code (the push codes carry exactly one status each).
  static func contractStatus(_ code: APIErrorCode) -> Int {
    switch code {
    case .invalidRequest, .rangeUnsupported, .queryNotApplicable: 400
    case .unauthorized: 401
    case .pairingRefused: 403
    case .apiNotFound, .queryNotFound, .targetNotFound: 404
    case .methodNotAllowed: 405
    case .deviceCapReached, .modelChanged: 409
    case .payloadTooLarge: 413
    case .rateLimited, .historyLimitExceeded: 429
    case .notReady, .pushUnavailable, .historyOverloaded, .sourceUnavailable, .cycleBuildFailed,
      .estateBundleIncoherent, .estateBundleMissing, .estateBundleStructure, .estateBundleUnparseable,
      .estateBundleUnreadable, .estateBundleVersion:
      503
    case .sourceTimeout: 504
    case .historyCancelled: 499
    case .internalError: 500
    }
  }

  static func server(_ status: Int, _ code: OpenEnum<APIErrorCode>) -> PulseError {
    .server(status: status, code: code, message: "m", retryAfter: nil)
  }

  static let unknownCode = server(500, .unknown("FUTURE_CODE"))

  /// Every non-`.server` error once per sub-case.
  static let nonServerErrors: [PulseError] =
    allUnreachableCauses.map(PulseError.unreachable)
    + [.timeout, .cancelled, .certificateUntrusted, .notReady]
    + allNonPulseCauses.map(PulseError.nonPulse)
    + [
      .bundle(kind: OpenEnum(rawValue: "missing"), message: "m"),
      .bundle(kind: .unknown("future-kind"), message: "m"),
      .decoding(DecodingDiagnostics(operation: .pairingRedeem, codingPath: "", kind: "patternMismatch")),
      .incompatible(.serverTooOld), .incompatible(.clientTooOld), .incompatible(.compatible),
    ]
}

/// `(error, expected)` row. A struct, not a tuple, so Swift Testing can describe it.
struct RefusalRow<Outcome: Sendable & Equatable>: Sendable, CustomTestStringConvertible {
  let error: PulseError
  let expected: Outcome
  var testDescription: String { "\(error) → \(expected)" }
}

// MARK: - Redeem

@Suite("Refusal mapping: redeem")
struct RefusalRedeemTests {
  /// The expected outcome for a known code: the five push refusals, else `.serverError`.
  nonisolated static func expectedRedeem(_ code: APIErrorCode) -> RedeemOutcome {
    switch code {
    case .pairingRefused: .tokenRefused
    case .deviceCapReached: .capReached
    case .rateLimited: .rateLimited
    case .pushUnavailable: .pushUnavailable
    case .methodNotAllowed: .notSetUp
    default: .serverError
    }
  }

  nonisolated static let serverRows: [RefusalRow<RedeemOutcome>] =
    APIErrorCode.allCases.map {
      RefusalRow(error: RefusalRows.server(RefusalRows.contractStatus($0), .known($0)), expected: expectedRedeem($0))
    } + [RefusalRow(error: RefusalRows.unknownCode, expected: .serverError)]

  nonisolated static let otherRows: [RefusalRow<RedeemOutcome>] =
    RefusalRows.allUnreachableCauses.map { RefusalRow(error: .unreachable($0), expected: .unreachable) }
    + [
      RefusalRow(error: .timeout, expected: .timedOut),
      RefusalRow(error: .cancelled, expected: .timedOut),
      RefusalRow(error: .certificateUntrusted, expected: .serverError),
      RefusalRow(error: .notReady, expected: .serverError),
    ]
    + RefusalRows.allNonPulseCauses.map { RefusalRow(error: .nonPulse($0), expected: .serverError) }
    + [
      RefusalRow(error: .bundle(kind: OpenEnum(rawValue: "missing"), message: "m"), expected: .serverError),
      RefusalRow(error: .bundle(kind: .unknown("future-kind"), message: "m"), expected: .serverError),
      RefusalRow(
        error: .decoding(DecodingDiagnostics(operation: .pairingRedeem, codingPath: "", kind: "patternMismatch")),
        expected: .serverError),
      RefusalRow(error: .incompatible(.serverTooOld), expected: .serverError),
      RefusalRow(error: .incompatible(.clientTooOld), expected: .serverError),
      RefusalRow(error: .incompatible(.compatible), expected: .serverError),
    ]

  nonisolated static let rows = serverRows + otherRows

  @Test("Every server code maps per the redeem table", arguments: serverRows)
  func serverCode(_ row: RefusalRow<RedeemOutcome>) {
    #expect(RefusalMapping.redeemOutcome(row.error) == row.expected)
  }

  @Test("Every non-server error maps per the redeem table", arguments: otherRows)
  func otherError(_ row: RefusalRow<RedeemOutcome>) {
    #expect(RefusalMapping.redeemOutcome(row.error) == row.expected)
  }

  @Test("The spec's explicit server rows")
  func specRows() {
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(403, .known(.pairingRefused))) == .tokenRefused)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(409, .known(.deviceCapReached))) == .capReached)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(429, .known(.rateLimited))) == .rateLimited)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(503, .known(.pushUnavailable))) == .pushUnavailable)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(405, .known(.methodNotAllowed))) == .notSetUp)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(400, .known(.invalidRequest))) == .serverError)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(413, .known(.payloadTooLarge))) == .serverError)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(500, .known(.internalError))) == .serverError)
    #expect(RefusalMapping.redeemOutcome(RefusalRows.server(401, .known(.unauthorized))) == .serverError)
  }

  @Test("Server errors match by code, never by status")
  func codeNotStatus() {
    for status in [200, 401, 403, 405, 409, 429, 500, 503] {
      #expect(RefusalMapping.redeemOutcome(RefusalRows.server(status, .known(.pairingRefused))) == .tokenRefused)
      #expect(RefusalMapping.redeemOutcome(RefusalRows.server(status, .known(.internalError))) == .serverError)
    }
  }

  @Test("The mapping never produces redeemed or storageFailed")
  func neverControllerOutcomes() {
    for row in Self.rows {
      let outcome = RefusalMapping.redeemOutcome(row.error)
      #expect(outcome != .redeemed && outcome != .storageFailed)
    }
  }

  @Test("The redeem table is non-empty")
  func nonEmpty() {
    #expect(!Self.serverRows.isEmpty)
    #expect(!Self.otherRows.isEmpty)
  }

  @Test("The redeem table covers every PulseError case, cause and code")
  func complete() {
    #expect(Set(Self.rows.map { RefusalRows.caseName($0.error) }) == RefusalRows.allCaseNames)
    #expect(Self.serverRows.count == APIErrorCode.allCases.count + 1)
    let causes = Self.rows.compactMap { row -> UnreachableCause? in
      if case .unreachable(let c) = row.error { c } else { nil }
    }
    #expect(Set(causes.map(\.rawValue)) == Set(RefusalRows.allUnreachableCauses.map(\.rawValue)))
    #expect(causes.count == 5)
    let nonPulse = Self.rows.compactMap { row -> String? in
      guard case .nonPulse(let cause) = row.error else { return nil }
      switch cause {
      case .redirect: return "redirect"
      case .unauthorized: return "unauthorized"
      case .notJSON: return "notJSON"
      }
    }
    #expect(Set(nonPulse) == ["redirect", "unauthorized", "notJSON"])
  }
}

// MARK: - Registration

@Suite("Refusal mapping: registration")
struct RefusalRegistrationTests {
  nonisolated static func expectedRegistration(_ code: APIErrorCode) -> RegistrationOutcome {
    switch code {
    case .unauthorized: .revoked
    case .methodNotAllowed: .capabilityLost
    case .pushUnavailable: .transient(.pushUnavailable)
    default: .transient(.serverError)
    }
  }

  nonisolated static let serverRows: [RefusalRow<RegistrationOutcome>] =
    APIErrorCode.allCases.map {
      RefusalRow(
        error: RefusalRows.server(RefusalRows.contractStatus($0), .known($0)), expected: expectedRegistration($0))
    } + [RefusalRow(error: RefusalRows.unknownCode, expected: .transient(.serverError))]

  nonisolated static let otherRows: [RefusalRow<RegistrationOutcome>] =
    RefusalRows.allUnreachableCauses.map { RefusalRow(error: .unreachable($0), expected: .transient(.unreachable)) }
    + [
      RefusalRow(error: .timeout, expected: .transient(.timeout)),
      RefusalRow(error: .cancelled, expected: .transient(.timeout)),
      RefusalRow(error: .certificateUntrusted, expected: .transient(.certificateUntrusted)),
      RefusalRow(error: .notReady, expected: .transient(.serverError)),
    ]
    + RefusalRows.allNonPulseCauses.map { RefusalRow(error: .nonPulse($0), expected: .transient(.nonPulse)) }
    + [
      RefusalRow(error: .bundle(kind: OpenEnum(rawValue: "missing"), message: "m"), expected: .transient(.serverError)),
      RefusalRow(error: .bundle(kind: .unknown("future-kind"), message: "m"), expected: .transient(.serverError)),
      RefusalRow(
        error: .decoding(DecodingDiagnostics(operation: .deviceRegister, codingPath: "seenAt", kind: "dataCorrupted")),
        expected: .transient(.decoding)),
      RefusalRow(error: .incompatible(.serverTooOld), expected: .transient(.serverError)),
      RefusalRow(error: .incompatible(.clientTooOld), expected: .transient(.serverError)),
      RefusalRow(error: .incompatible(.compatible), expected: .transient(.serverError)),
    ]

  nonisolated static let rows = serverRows + otherRows

  @Test("Every server code maps per the registration table", arguments: serverRows)
  func serverCode(_ row: RefusalRow<RegistrationOutcome>) {
    #expect(RefusalMapping.registrationOutcome(row.error) == row.expected)
  }

  @Test("Every non-server error maps per the registration table", arguments: otherRows)
  func otherError(_ row: RefusalRow<RegistrationOutcome>) {
    #expect(RefusalMapping.registrationOutcome(row.error) == row.expected)
  }

  @Test("A bare 401 or 403 without an envelope is transient, never revoked")
  func bareUnauthorizedIsTransient() {
    #expect(RefusalMapping.registrationOutcome(.nonPulse(.unauthorized(status: 401))) == .transient(.nonPulse))
    #expect(RefusalMapping.registrationOutcome(.nonPulse(.unauthorized(status: 403))) == .transient(.nonPulse))
  }

  @Test("Cancellation is a transient timeout")
  func cancelledIsTimeout() {
    #expect(RefusalMapping.registrationOutcome(.cancelled) == .transient(.timeout))
  }

  @Test("The spec's explicit server rows")
  func specRows() {
    #expect(RefusalMapping.registrationOutcome(RefusalRows.server(401, .known(.unauthorized))) == .revoked)
    #expect(RefusalMapping.registrationOutcome(RefusalRows.server(405, .known(.methodNotAllowed))) == .capabilityLost)
    #expect(
      RefusalMapping.registrationOutcome(RefusalRows.server(503, .known(.pushUnavailable)))
        == .transient(.pushUnavailable))
    for (status, code) in [
      (400, APIErrorCode.invalidRequest), (413, .payloadTooLarge), (429, .rateLimited), (409, .deviceCapReached),
      (403, .pairingRefused), (500, .internalError),
    ] {
      #expect(RefusalMapping.registrationOutcome(RefusalRows.server(status, .known(code))) == .transient(.serverError))
    }
  }

  @Test("Server errors match by code, never by status")
  func codeNotStatus() {
    #expect(RefusalMapping.registrationOutcome(RefusalRows.server(401, .known(.internalError))) == .transient(.serverError))
    #expect(RefusalMapping.registrationOutcome(RefusalRows.server(401, .unknown("FUTURE_CODE"))) == .transient(.serverError))
    for status in [200, 403, 500, 503] {
      #expect(RefusalMapping.registrationOutcome(RefusalRows.server(status, .known(.unauthorized))) == .revoked)
    }
  }

  @Test("The mapping never produces apnsUnavailable or storage")
  func neverControllerCodes() {
    for row in Self.rows {
      let outcome = RefusalMapping.registrationOutcome(row.error)
      #expect(outcome != .transient(.apnsUnavailable) && outcome != .transient(.storage))
      #expect(outcome != .ok)
    }
  }

  @Test("The registration table is non-empty")
  func nonEmpty() {
    #expect(!Self.serverRows.isEmpty)
    #expect(!Self.otherRows.isEmpty)
  }

  @Test("The registration table covers every PulseError case, cause and code")
  func complete() {
    #expect(Set(Self.rows.map { RefusalRows.caseName($0.error) }) == RefusalRows.allCaseNames)
    #expect(Self.serverRows.count == APIErrorCode.allCases.count + 1)
    #expect(Self.otherRows.filter { RefusalRows.caseName($0.error) == "unreachable" }.count == 5)
    #expect(Self.otherRows.filter { RefusalRows.caseName($0.error) == "nonPulse" }.count
      == RefusalRows.allNonPulseCauses.count)
  }
}

// MARK: - Unregister

@Suite("Refusal mapping: unregister succeeded")
struct UnregisterSucceededTests {
  nonisolated static let allErrorCodes: [RegistrationErrorCode] = [
    .unreachable, .timeout, .pushUnavailable, .serverError, .decoding, .certificateUntrusted, .nonPulse,
    .apnsUnavailable, .storage,
  ]

  nonisolated static let rows: [UnregisterRow] =
    [UnregisterRow(outcome: .ok, expected: true), UnregisterRow(outcome: .revoked, expected: true),
     UnregisterRow(outcome: .capabilityLost, expected: false)]
    + allErrorCodes.map { UnregisterRow(outcome: .transient($0), expected: false) }

  struct UnregisterRow: Sendable, CustomTestStringConvertible {
    let outcome: RegistrationOutcome
    let expected: Bool
    var testDescription: String { "\(outcome) → \(expected)" }
  }

  @Test("True only for ok and revoked", arguments: rows)
  func unregister(_ row: UnregisterRow) {
    #expect(RefusalMapping.unregisterSucceeded(row.outcome) == row.expected)
  }

  @Test("The unregister table is non-empty")
  func nonEmpty() {
    #expect(!Self.rows.isEmpty)
  }

  @Test("The unregister table covers every outcome and error code")
  func complete() {
    let names = Set(Self.rows.map { row -> String in
      switch row.outcome {
      case .ok: "ok"
      case .revoked: "revoked"
      case .capabilityLost: "capabilityLost"
      case .transient(let code): "transient.\(code.rawValue)"
      }
    })
    #expect(names.count == 3 + 9)
    #expect(Self.rows.filter(\.expected).count == 2)
  }
}
