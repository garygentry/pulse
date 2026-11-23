import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

extension WebParityTests {
  /// `code` and `isRetryable` of `HistoryFailure.classify` for a server error with each code, after the recorded
  /// differences. Two cases differ from the web by design and are asserted as such:
  /// - `INVALID_REQUEST` (the recorded difference): the app shows the server message with a retry, as every generic
  ///   failure, so it classifies to `.generic` with code `INTERNAL_ERROR` and is retryable.
  /// - `QUERY_NOT_FOUND`: the app omits the chart (`.omitted`), so no Retry control exists and `isRetryable` is
  ///   `false`; the web leaves the code out of its non-retryable set. The code itself matches.
  @Test(arguments: ParityCorpus.cases("historyErrors"))
  func historyErrors(_ c: ParityCase) throws {
    let raw = try #require(c.args["code"]).decode(String.self)
    let error = PulseError.server(status: 500, code: OpenEnum(rawValue: raw), message: "server text", retryAfter: nil)
    let failure = try #require(HistoryFailure.classify(error, offered: RangeID.allCases, current: .h24))
    let expected = ParityInputs.applyingDifferences(c.expected, area: "historyErrors", code: raw)
    let webCode = try #require(expected["webCode"]).decode(String.self)
    let retryable = try #require(expected["retryable"]).decode(Bool.self)
    switch raw {
    case APIErrorCode.invalidRequest.rawValue:
      #expect(retryable == true, "the recorded difference makes INVALID_REQUEST retryable")
      #expect(failure == .generic(message: "server text"), "\(c)")
      #expect(failure.code == APIErrorCode.internalError.rawValue, "\(c)")
      #expect(failure.isRetryable, "\(c)")
    case APIErrorCode.queryNotFound.rawValue:
      #expect(failure == .omitted, "\(c)")
      #expect(failure.code == webCode, "\(c)")
      #expect(!failure.isRetryable, "\(c): an omitted chart has no Retry control")
    default:
      #expect(failure.code == webCode, "\(c)")
      #expect(failure.isRetryable == retryable, "\(c)")
      if webCode == APIErrorCode.internalError.rawValue {
        #expect(failure == .generic(message: "server text"), "\(c)")
      }
    }
  }

  @Test(arguments: ParityCorpus.cases("chartValue"))
  func chartValue(_ c: ParityCase) throws {
    guard case .inline(_, let value) = c.input else {
      Issue.record("\(c): expected an inline input")
      return
    }
    let unit = try #require(value["unit"]).decode(String.self)
    let number: Double
    switch try #require(value["value"]) {
    case .number(let n): number = n
    case .string(let s): number = try #require(Double(s))
    default:
      Issue.record("\(c): value is neither a number nor a string")
      return
    }
    let expected = try #require(c.expected["text"]).decode(String.self)
    let text = ChartSeries.formatValue(number, unit: OpenEnum(rawValue: unit))
    #expect(text == expected, "\(c)")
  }
}

// MARK: Links

extension WebParityTests {
  /// The app accepts a URL exactly when the pinned `app` flag says so (the web's acceptance minus URLs with
  /// userinfo). An accepted Grafana URL is opened as received; the web's href normalisation is not compared.
  @Test(arguments: ParityCorpus.cases("safeLinks"))
  func safeLinks(_ c: ParityCase) throws {
    let raw = try #require(c.args["url"]).decode(String.self)
    let app = try #require(c.expected["app"]).decode(Bool.self)
    let url = ExternalLinkPolicy.openable(raw)
    #expect((url != nil) == app, "\(c)")
    if let url, try #require(c.expected["safeGrafanaHref"]) != .null {
      #expect(url.absoluteString == raw, "\(c)")
    }
  }
}
