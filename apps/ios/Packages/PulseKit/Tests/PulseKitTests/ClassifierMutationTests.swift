import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// The mutation refusal rows: every refusal fixture classifies to `.server(…, reason:)` whose
/// `MutationRefusalReason` is the fixture's `details.reason`; proxy pages stay non-Pulse; ill-formed reasons drop.
@Suite("Classifier: mutation refusals carry details.reason")
struct ClassifierMutationTests {
  typealias S = ClientTestSupport
  static let now = Date(timeIntervalSince1970: 1_800_000_000)
  static let groups: Set<String> = ["mutations-ack", "mutations-ack-remove", "mutations-silence",
                                    "mutations-silence-expire"]

  /// Every accepted error fixture in the four mutation groups, except the unknown-reason probes.
  static func refusalEntries() throws -> [FixtureEntry] {
    try FixtureCatalog.entries().filter {
      groups.contains($0.group) && $0.kind == .known(.error) && $0.expect == .accept
        && !$0.scenario.hasPrefix("unknown-enum-")
    }
  }

  /// A mutation endpoint under the `.envelope` auth-failure profile.
  static var endpoint: Endpoint {
    Endpoint(operation: .acknowledge, method: .post, path: [.literal("api"), .literal("mutations"), .literal("acks")],
             query: [], conditionalView: nil, timeout: .seconds(10), expects: .json, headers: [:],
             body: Data("{}".utf8), authorization: BearerAuthorization(TestCredential.a), authFailure: .envelope)
  }

  static func classify(_ status: Int, _ headers: [String: String], body: Data) -> ResponseDisposition {
    Classifier.classify(response: S.response(status, headers), body: body, endpoint: endpoint,
                        sentConditional: false, now: now)
  }

  static func envelope(_ details: String) -> ErrorEnvelope {
    try! JSONDecoder().decode(ErrorEnvelope.self,
                              from: Data(#"{"code":"INVALID_REQUEST","message":"m","details":\#(details)}"#.utf8))
  }

  @Test("The four mutation groups hold refusal fixtures", .tags(.fixtures))
  func nonEmpty() throws {
    let entries = try Self.refusalEntries()
    #expect(Set(entries.map(\.group)) == Self.groups)
  }

  @Test("Each refusal fixture classifies to .server with its reason", .tags(.fixtures), arguments: try refusalEntries())
  func refusalFixture(_ entry: FixtureEntry) throws {
    let data = try FixtureCatalog.locate().data(for: entry)
    let body = try JSONDecoder().decode(ErrorEnvelope.self, from: data)
    guard case .string(let expected)? = body.details?["reason"] else {
      Issue.record("\(entry) has no string details.reason")
      return
    }
    let status = try #require(entry.status)
    guard case .failure(let error) = Self.classify(status, S.json, body: data) else {
      Issue.record("\(entry) did not classify as a failure")
      return
    }
    guard case .server(let gotStatus, let code, _, _, let reason) = error else {
      Issue.record("\(entry) classified as \(error), not .server")
      return
    }
    #expect(gotStatus == status)
    #expect(code == body.code)
    #expect(reason == expected)
    #expect(MutationRefusalReason(error) == MutationRefusalReason(rawValue: expected))
  }

  @Test("A proxy 401/403 is unauthorized, not a refusal", arguments: [401, 403])
  func proxyAuth(_ status: Int) {
    #expect(Self.classify(status, ["Content-Type": "text/html"], body: Data("<html>login</html>".utf8))
            == .failure(.nonPulse(.unauthorized(status: status))))
  }

  @Test("A proxy 413/502/504 HTML page is not JSON", arguments: [413, 502, 504])
  func proxyHTML(_ status: Int) {
    #expect(Self.classify(status, ["Content-Type": "text/html"], body: Data("<html>proxy</html>".utf8))
            == .failure(.nonPulse(.notJSON(contentType: "text/html"))))
  }

  @Test("A well-formed reason is kept", arguments: ["a", "write-failed", "upstream-upstream-status",
                                                    "a" + String(repeating: "b", count: 63)])
  func wellFormed(_ reason: String) {
    #expect(Classifier.refusalReason(Self.envelope(#"{"reason":"\#(reason)"}"#)) == reason)
  }

  @Test("A non-string or ill-formed reason is nil",
        arguments: [#"{"reason":1}"#, #"{"reason":true}"#, #"{"reason":null}"#, #"{"reason":""}"#,
                    #"{"reason":"Write-Failed"}"#, #"{"reason":"1st"}"#, #"{"reason":"-x"}"#,
                    #"{"reason":"has space"}"#, #"{"reason":"under_score"}"#, #"{"reason":"x\n"}"#,
                    #"{"other":"write-failed"}"#,
                    #"{"reason":"a\#(String(repeating: "b", count: 64))"}"#])
  func illFormed(_ details: String) {
    #expect(Classifier.refusalReason(Self.envelope(details)) == nil)
  }

  @Test("An envelope with no details has no reason")
  func noDetails() throws {
    let envelope = try JSONDecoder().decode(ErrorEnvelope.self, from: Data(#"{"code":"INTERNAL_ERROR","message":"m"}"#.utf8))
    #expect(Classifier.refusalReason(envelope) == nil)
  }

  @Test("An ill-formed reason classifies to .server with a nil reason")
  func illFormedClassified() {
    let body = Data(#"{"code":"INVALID_REQUEST","message":"m","details":{"reason":7}}"#.utf8)
    #expect(Self.classify(400, S.json, body: body)
            == .failure(.server(status: 400, code: .known(.invalidRequest), message: "m", retryAfter: nil)))
  }

  @Test("logName appends the reason only when present")
  func logName() {
    #expect(PulseError.server(status: 409, code: .known(.invalidRequest), message: "m", retryAfter: nil).logName
            == "server.409.INVALID_REQUEST")
    #expect(PulseError.server(status: 409, code: .known(.invalidRequest), message: "m", retryAfter: nil,
                              reason: "idempotency-conflict").logName
            == "server.409.INVALID_REQUEST.idempotency-conflict")
  }
}
