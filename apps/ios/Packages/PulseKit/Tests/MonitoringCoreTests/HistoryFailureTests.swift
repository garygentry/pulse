import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("HistoryFailure classifies every history error per the failure table")
struct HistoryFailureTests {
  static func server(_ code: String, message: String = "msg", retryAfter: Duration? = nil) -> PulseError {
    .server(status: 503, code: OpenEnum(rawValue: code), message: message, retryAfter: retryAfter)
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let error: PulseError
    let failure: HistoryFailure
    let retryable: Bool
    let code: String?
    var testDescription: String { "\(failure)" }
  }

  nonisolated static let rows: [Row] = [
    Row(error: server("HISTORY_OVERLOADED", retryAfter: .seconds(3)), failure: .overloaded(retryAfter: .seconds(3)),
        retryable: true, code: "HISTORY_OVERLOADED"),
    Row(error: server("SOURCE_UNAVAILABLE"), failure: .sourceUnavailable, retryable: true, code: "SOURCE_UNAVAILABLE"),
    Row(error: server("SOURCE_TIMEOUT"), failure: .sourceTimeout, retryable: true, code: "SOURCE_TIMEOUT"),
    Row(error: server("TARGET_NOT_FOUND"), failure: .targetNotFound, retryable: false, code: "TARGET_NOT_FOUND"),
    Row(error: server("QUERY_NOT_APPLICABLE"), failure: .notApplicable, retryable: false, code: "QUERY_NOT_APPLICABLE"),
    Row(error: server("MODEL_CHANGED"), failure: .modelChanged, retryable: true, code: "MODEL_CHANGED"),
    Row(error: server("HISTORY_LIMIT_EXCEEDED"), failure: .limitExceeded, retryable: true, code: "HISTORY_LIMIT_EXCEEDED"),
    Row(error: server("HISTORY_CANCELLED"), failure: .cancelledByServer, retryable: true, code: "HISTORY_CANCELLED"),
    Row(error: server("QUERY_NOT_FOUND"), failure: .omitted, retryable: false, code: "QUERY_NOT_FOUND"),
    Row(error: .bundle(kind: .known(.missing), message: "x"), failure: .bundle(kind: .known(.missing)),
        retryable: true, code: "INTERNAL_ERROR"),
    Row(error: .bundle(kind: .unknown("new"), message: "x"), failure: .bundle(kind: .unknown("new")),
        retryable: true, code: "INTERNAL_ERROR"),
    Row(error: server("INVALID_REQUEST", message: "bad range"), failure: .generic(message: "bad range"),
        retryable: true, code: "INTERNAL_ERROR"),
    Row(error: server("INTERNAL_ERROR", message: "boom"), failure: .generic(message: "boom"),
        retryable: true, code: "INTERNAL_ERROR"),
    Row(error: server("SOMETHING_NEW", message: "new"), failure: .generic(message: "new"),
        retryable: true, code: "INTERNAL_ERROR"),
    Row(error: .decoding(DecodingDiagnostics(operation: .targetHistory, codingPath: "series", kind: "typeMismatch")),
        failure: .generic(message: ""), retryable: true, code: "INTERNAL_ERROR"),
    Row(error: .unreachable(.offline), failure: .transport, retryable: true, code: nil),
    Row(error: .timeout, failure: .transport, retryable: true, code: nil),
    Row(error: .certificateUntrusted, failure: .transport, retryable: true, code: nil),
    Row(error: .nonPulse(.notJSON(contentType: nil)), failure: .transport, retryable: true, code: nil),
    Row(error: .notReady, failure: .transport, retryable: true, code: nil),
  ]

  @Test("Each table row", arguments: rows)
  func row(_ row: Row) {
    let failure = HistoryFailure.classify(row.error, offered: [.h1, .h6], current: .h6)
    #expect(failure == row.failure)
    #expect(failure?.isRetryable == row.retryable)
    #expect(failure?.code == row.code)
  }

  @Test("cancelled and incompatible classify to nil")
  func renderNothing() {
    #expect(HistoryFailure.classify(.cancelled, offered: [], current: nil) == nil)
    #expect(HistoryFailure.classify(.incompatible(.serverTooOld), offered: [], current: nil) == nil)
  }

  @Test("rangeUnsupported suggests the largest offered range strictly shorter than current")
  func rangeUnsupported() {
    let error = Self.server("RANGE_UNSUPPORTED")
    let classify = { (offered: [RangeID], current: RangeID?) in
      HistoryFailure.classify(error, offered: offered, current: current)
    }
    #expect(classify([.h1, .d7, .h6], .h24) == .rangeUnsupported(suggested: .h6))
    #expect(classify([.h24, .h1], .h24) == .rangeUnsupported(suggested: .h1))
    #expect(classify([.h1, .h6], .h1) == .rangeUnsupported(suggested: nil))
    #expect(classify([.h1, .h6], nil) == .rangeUnsupported(suggested: nil))
    #expect(classify([.h1], .h6)?.isRetryable == true)
    #expect(classify([.h1], .h6)?.code == "RANGE_UNSUPPORTED")
  }
}
