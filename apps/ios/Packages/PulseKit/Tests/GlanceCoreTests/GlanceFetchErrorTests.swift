import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import GlanceCore

@Suite struct GlanceFetchErrorTests {
  struct Case: Sendable, CustomTestStringConvertible {
    let error: PulseError
    let expected: GlanceFetchError
    var testDescription: String { "\(error) → \(expected)" }
  }

  static let decoding = DecodingDiagnostics(operation: .overview, codingPath: "hosts[0]", kind: "keyNotFound")

  static let cases: [Case] =
    [UnreachableCause.noRoute, .dns, .refused, .lost, .offline].map { Case(error: .unreachable($0), expected: .unreachable) }
    + [
      Case(error: .timeout, expected: .timeout),
      Case(error: .cancelled, expected: .timeout),
      Case(error: .certificateUntrusted, expected: .certificate),
      Case(error: .nonPulse(.redirect(status: 302)), expected: .nonPulse),
      Case(error: .nonPulse(.unauthorized(status: 401)), expected: .nonPulse),
      Case(error: .nonPulse(.unauthorized(status: 403)), expected: .nonPulse),
      Case(error: .nonPulse(.notJSON(contentType: "text/html")), expected: .nonPulse),
      Case(error: .nonPulse(.notJSON(contentType: nil)), expected: .nonPulse),
      Case(error: .incompatible(.serverTooOld), expected: .incompatible),
      Case(error: .incompatible(.clientTooOld), expected: .incompatible),
      Case(error: .notReady, expected: .server),
      Case(error: .server(status: 500, code: OpenEnum(rawValue: "INTERNAL"), message: "boom", retryAfter: nil),
           expected: .server),
      Case(error: .server(status: 429, code: OpenEnum(rawValue: "RATE_LIMITED"), message: "slow", retryAfter: .seconds(5),
                          reason: "too-many"),
           expected: .server),
      Case(error: .bundle(kind: OpenEnum(rawValue: "missing"), message: "no bundle"), expected: .server),
      Case(error: .decoding(decoding), expected: .server),
    ]

  @Test(arguments: cases)
  func classifies(_ c: Case) {
    #expect(GlanceFetchError(c.error) == c.expected)
  }

  @Test func everyFetchErrorIsReachable() {
    let produced = Set(Self.cases.map(\.expected.rawValue))
    #expect(produced == ["unreachable", "timeout", "certificate", "nonPulse", "incompatible", "server"])
  }

  /// The classifier has no `default:` arm, so a new `PulseError` case is a compile error rather than a silent guess.
  @Test func classifierSwitchHasNoDefault() throws {
    let text = try SourceTree.read("Packages/PulseKit/Sources/GlanceCore/GlanceSnapshot.swift")
    let start = try #require(text.range(of: "public init(_ error: PulseError)"))
    let rest = text[start.upperBound...]
    let end = try #require(rest.range(of: "\n  }\n"))
    let body = rest[..<end.lowerBound]
    #expect(body.contains("switch error"))
    #expect(!body.contains("default"))
  }
}
