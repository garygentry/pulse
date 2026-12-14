import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// `FollowRefusal(_:)` classifies by reason first, then code, against the push-follow error fixtures.
@Suite("FollowRefusal classification")
struct FollowRefusalTests {
  typealias S = ClientTestSupport

  /// Classifies a push-follow error fixture against the follow endpoint, then reads it as a `FollowRefusal`.
  static func refusal(scenario: String) throws -> FollowRefusal {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.follow.rawValue, kind: .error, scenario: scenario)
    let status = try #require(entry.status)
    let endpoint = PushFixtureCheck.followEndpoint(.put, expects: .json, body: Data("{}".utf8))
    let disposition = Classifier.classify(response: S.response(status, S.json), body: try catalog.data(for: entry),
                                          endpoint: endpoint, sentConditional: false,
                                          now: Date(timeIntervalSince1970: 1_800_000_000))
    guard case .failure(let error) = disposition else {
      Issue.record("\(scenario) did not classify as a failure")
      return .rejected
    }
    return FollowRefusal(error)
  }

  @Test("409 follow-limit is limitReached", .tags(.fixtures))
  func followLimit() throws { #expect(try Self.refusal(scenario: "follow-limit") == .limitReached) }

  @Test("404 alert-not-found is alertNotFound", .tags(.fixtures))
  func alertNotFound() throws { #expect(try Self.refusal(scenario: "alert-not-found") == .alertNotFound) }

  @Test("401 UNAUTHORIZED is unauthorized", .tags(.fixtures))
  func unauthorized() throws { #expect(try Self.refusal(scenario: "unauthorized") == .unauthorized) }

  @Test("503 PUSH_UNAVAILABLE is unavailable", .tags(.fixtures))
  func pushUnavailable() throws { #expect(try Self.refusal(scenario: "push-unavailable") == .unavailable) }

  @Test("400 and 413 are rejected", .tags(.fixtures), arguments: ["invalid-request", "payload-too-large"])
  func rejected(_ scenario: String) throws { #expect(try Self.refusal(scenario: scenario) == .rejected) }

  @Test("405 METHOD_NOT_ALLOWED is unavailable")
  func methodNotAllowed() {
    #expect(FollowRefusal(.server(status: 405, code: .known(.methodNotAllowed), message: "m", retryAfter: nil))
            == .unavailable)
  }

  @Test("Reason wins over code")
  func reasonFirst() {
    #expect(FollowRefusal(.server(status: 404, code: .known(.unauthorized), message: "m", retryAfter: nil,
                                  reason: "alert-not-found")) == .alertNotFound)
  }

  @Test("An API_NOT_FOUND without a reason is rejected")
  func notFoundNoReason() {
    #expect(FollowRefusal(.server(status: 404, code: .known(.apiNotFound), message: "m", retryAfter: nil))
            == .rejected)
  }

  @Test("Transport failures are transport",
        arguments: [PulseError.unreachable(.offline), .timeout, .certificateUntrusted, .cancelled])
  func transport(_ error: PulseError) { #expect(FollowRefusal(error) == .transport) }

  @Test("Non-Pulse and other failures are rejected",
        arguments: [PulseError.nonPulse(.notJSON(contentType: "text/html")), .nonPulse(.unauthorized(status: 401)),
                    .notReady])
  func otherRejected(_ error: PulseError) { #expect(FollowRefusal(error) == .rejected) }
}
