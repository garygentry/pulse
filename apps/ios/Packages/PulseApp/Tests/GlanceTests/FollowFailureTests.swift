import ActivityKit
import Foundation
import PulseKit
import PulseTestSupport
import Testing
@testable import Glance

/// `FollowFailure` classification (through `FollowRefusal`, never the status alone) and its copy.
@Suite struct FollowFailureTests {
  static func server(_ status: Int, _ code: APIErrorCode, reason: String? = nil) -> PulseError {
    .server(status: status, code: .known(code), message: "server message text", retryAfter: nil, reason: reason)
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let error: PulseError
    let expected: FollowFailure
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "409 follow-limit", error: server(409, .invalidRequest, reason: "follow-limit"), expected: .followLimit),
    Row(name: "404 alert-not-found", error: server(404, .apiNotFound, reason: "alert-not-found"), expected: .alertGone),
    Row(name: "401 envelope", error: server(401, .unauthorized), expected: .unpaired),
    Row(name: "405 method not allowed", error: server(405, .methodNotAllowed), expected: .unavailable),
    Row(name: "503 push unavailable", error: server(503, .pushUnavailable), expected: .unavailable),
    Row(name: "400 invalid request", error: server(400, .invalidRequest), expected: .server),
    Row(name: "413 payload too large", error: server(413, .payloadTooLarge), expected: .server),
    Row(name: "500 internal", error: server(500, .internalError), expected: .server),
    Row(name: "unknown code", error: .server(status: 418, code: .unknown("FUTURE_CODE"), message: "m", retryAfter: nil,
                                             reason: nil), expected: .server),
    Row(name: "decoding", error: .decoding(DecodingDiagnostics(operation: .follow, codingPath: "endsAt", kind: "typeMismatch")),
        expected: .server),
    Row(name: "non-Pulse redirect", error: .nonPulse(.redirect(status: 302)), expected: .server),
    Row(name: "non-Pulse 401", error: .nonPulse(.unauthorized(status: 401)), expected: .server),
    Row(name: "non-Pulse not JSON", error: .nonPulse(.notJSON(contentType: "text/html")), expected: .server),
    Row(name: "not ready", error: .notReady, expected: .server),
    Row(name: "bundle", error: .bundle(kind: .known(.missing), message: "m"), expected: .server),
    Row(name: "incompatible", error: .incompatible(.serverTooOld), expected: .server),
    Row(name: "unreachable", error: .unreachable(.refused), expected: .unreachable),
    Row(name: "offline", error: .unreachable(.offline), expected: .unreachable),
    Row(name: "certificate untrusted", error: .certificateUntrusted, expected: .unreachable),
    Row(name: "timeout", error: .timeout, expected: .timedOut),
    Row(name: "cancelled", error: .cancelled, expected: .timedOut),
  ]

  @Test(arguments: rows)
  func classifiesThroughFollowRefusal(_ row: Row) {
    #expect(FollowFailure(row.error) == row.expected)
  }

  /// A 409 or 404 without its `reason`, or with another reason, is never the picker or "alert gone".
  @Test(arguments: [
    server(409, .invalidRequest), server(409, .invalidRequest, reason: "other-reason"),
    server(409, .invalidRequest, reason: "alert-not-found-ish"),
    server(404, .apiNotFound), server(404, .apiNotFound, reason: "other-reason"),
    server(404, .apiNotFound, reason: "follow-limits"),
  ])
  func statusAloneNeverLimitOrGone(_ error: PulseError) {
    let failure = FollowFailure(error)
    #expect(failure != .followLimit)
    #expect(failure != .alertGone)
    #expect(failure == .server)
  }

  /// The reason wins even under an unexpected status or code.
  @Test func reasonWinsOverStatus() {
    #expect(FollowFailure(Self.server(400, .invalidRequest, reason: "follow-limit")) == .followLimit)
    #expect(FollowFailure(Self.server(500, .internalError, reason: "alert-not-found")) == .alertGone)
  }

  // MARK: ActivityKit errors

  /// Every `ActivityAuthorizationError` case in the iOS 26/27 SDK.
  static let activityRows: [(ActivityAuthorizationError, FollowFailure)] = [
    (.denied, .activitiesDisabled), (.unentitled, .activitiesDisabled),
    (.unsupported, .activitiesDisabled), (.unsupportedTarget, .activitiesDisabled),
    (.globalMaximumExceeded, .systemLimit), (.targetMaximumExceeded, .systemLimit),
    (.visibility, .notForeground),
    (.attributesTooLarge, .systemError), (.persistenceFailure, .systemError),
    (.missingProcessIdentifier, .systemError), (.malformedActivityIdentifier, .systemError),
    (.reconnectNotPermitted, .systemError),
  ]

  @Test func activityErrorMapping() {
    for (error, expected) in Self.activityRows {
      #expect(FollowFailure(activityError: error) == expected, "\(error)")
    }
  }

  @Test func otherErrorsAreSystemError() {
    #expect(FollowFailure(activityError: NSError(domain: "com.example.test", code: 7)) == .systemError)
    #expect(FollowFailure(activityError: CancellationError()) == .systemError)
    #expect(FollowFailure(activityError: PulseError.timeout) == .systemError)
  }

  // MARK: Copy

  enum Shape: CaseIterable {
    case activitiesDisabled, systemLimit, notForeground, systemError, noToken, notPushServer, followLimit
    case alertGone, unpaired, unavailable, unreachable, timedOut, server
  }

  /// Exhaustive (no `default`): a new case fails to compile until it has a shape.
  static func shape(of failure: FollowFailure) -> Shape {
    switch failure {
    case .activitiesDisabled: .activitiesDisabled
    case .systemLimit: .systemLimit
    case .notForeground: .notForeground
    case .systemError: .systemError
    case .noToken: .noToken
    case .notPushServer: .notPushServer
    case .followLimit: .followLimit
    case .alertGone: .alertGone
    case .unpaired: .unpaired
    case .unavailable: .unavailable
    case .unreachable: .unreachable
    case .timedOut: .timedOut
    case .server: .server
    }
  }

  static let exemplars: [FollowFailure] = [
    .activitiesDisabled, .systemLimit, .notForeground, .systemError, .noToken, .notPushServer, .followLimit,
    .alertGone, .unpaired, .unavailable, .unreachable, .timedOut, .server,
  ]

  @Test func exemplarsCoverEveryCase() {
    #expect(Set(Self.exemplars.map(Self.shape(of:))) == Set(Shape.allCases))
  }

  @Test func everyCaseHasSafeCopy() {
    let credential = String(repeating: "A", count: 43)
    let token = String(repeating: "0", count: 64)
    var texts: [String] = []
    for failure in Self.exemplars {
      for server in [nil, "", "Example"] as [String?] {
        let text = String(localized: GlanceStrings.followFailure(failure, server: server))
        texts.append(text)
        #expect(!text.trimmingCharacters(in: .whitespaces).isEmpty, "\(failure)")
        #expect(!text.contains("%@"), "\(failure)")
        for forbidden in ["http", "://", credential, token, "server message text", "follow-limit", "alert-not-found",
                          "Idempotency", "X-Pulse-Device", "Bearer"] {
          #expect(!text.contains(forbidden), "\(failure): \(text)")
        }
        #expect(text.range(of: "[0-9a-fA-F]{16,}", options: .regularExpression) == nil, "\(failure): \(text)")
      }
    }
    // Distinct copy for distinct failures.
    let withServer = Self.exemplars.map { String(localized: GlanceStrings.followFailure($0, server: "Example")) }
    #expect(Set(withServer).count == Self.exemplars.count)
  }

  @Test func serverSubstitution() {
    #expect(String(localized: GlanceStrings.followFailure(.unpaired, server: "Example"))
              == "This iPhone is no longer paired with Example")
    #expect(String(localized: GlanceStrings.followFailure(.unavailable, server: nil))
              == "Live Activities are unavailable on the server")
    #expect(String(localized: GlanceStrings.followFailure(.alertGone, server: "Example")) == "The alert is no longer active")
  }

  /// No plain `default:` anywhere in the file; only `@unknown default` over the non-frozen SDK enum.
  @Test func classificationSourceHasNoDefault() throws {
    let source = try SourceTree.read("Packages/PulseApp/Sources/Glance/LiveActivity/LiveActivityController.swift")
    let plain = source.components(separatedBy: "default:").count - 1
    let unknown = source.components(separatedBy: "@unknown default:").count - 1
    #expect(plain == unknown)
    #expect(unknown == 1)
  }
}
