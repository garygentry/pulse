import ActivityKit
import ConnectionStore
import Foundation
import GlanceCore
import PulseKit

// MARK: - Notice seam

/// The Live Activity's success and failure feedback: the same notices as notification actions. `GlanceNotices`
/// conforms. Copy, the `pulseGlance` userInfo and the notice tap router belong to the notices.
@MainActor public protocol LiveActivityNoticePosting: AnyObject {
  /// `.applied`: a passive "Acknowledged by you" notice. Every other outcome except `.alreadyInFlight`: a failure notice
  /// naming the alert, the action and the reason, with `retryKey`, tapping to alert detail.
  func postLiveActivityOutcome(_ outcome: WriteOutcome, server: ServerID, fingerprint: String, alertName: String,
                               retryKey: IdempotencyKey) async
  /// A follow failure that happened while detail was not on screen (token rotation, reconciliation): a passive notice.
  func postFollowProblem(_ failure: FollowFailure, server: ServerID, fingerprint: String, alertName: String) async
}

// MARK: - FollowFailure

/// Why following failed. Each case has copy in `GlanceStrings.followFailure(_:server:)`. Never carries server message
/// text or tokens.
public enum FollowFailure: Sendable, Equatable, Hashable {
  /// `ActivityAuthorizationError.denied/.unentitled/.unsupported/.unsupportedTarget`.
  case activitiesDisabled
  /// `.globalMaximumExceeded/.targetMaximumExceeded`: the system's own limit.
  case systemLimit
  /// `.visibility`: requested while not in the foreground.
  case notForeground
  /// Any other ActivityKit error.
  case systemError
  /// No push token in time, or a token failing the hex/length check.
  case noToken
  /// No credential, or the server is no longer the push server.
  case notPushServer
  /// `FollowRefusal.limitReached` and no candidate could be offered.
  case followLimit
  /// `FollowRefusal.alertNotFound` (404 `alert-not-found`): the alert is no longer active.
  case alertGone
  /// `FollowRefusal.unauthorized` (401 envelope): this iPhone is no longer paired with the server.
  case unpaired
  /// `FollowRefusal.unavailable` (405/503), or the capability vanished.
  case unavailable
  /// `FollowRefusal.transport` from `.unreachable` or `.certificateUntrusted` (TLS).
  case unreachable
  /// `FollowRefusal.transport` from `.timeout` or `.cancelled`.
  case timedOut
  /// `FollowRefusal.rejected`: any other server error, decoding failure or non-Pulse response.
  case server

  /// Classifies a thrown follow error through `FollowRefusal(error)`, which reads `reason` first, then `code`; never
  /// the status alone and never the message. A 409 or 404 without its reason is never `.followLimit` or `.alertGone`.
  public init(_ error: PulseError) {
    switch FollowRefusal(error) {
    case .limitReached: self = .followLimit
    case .alertNotFound: self = .alertGone
    case .unauthorized: self = .unpaired
    case .unavailable: self = .unavailable
    case .rejected: self = .server
    case .transport: self = Self.transport(error)
    }
  }

  /// Splits a transport error by the underlying `PulseError`.
  private static func transport(_ error: PulseError) -> FollowFailure {
    switch error {
    case .unreachable, .certificateUntrusted: .unreachable
    case .timeout, .cancelled: .timedOut
    case .nonPulse, .notReady, .server, .bundle, .decoding, .incompatible: .server
    }
  }

  /// Classifies an ActivityKit request error; anything that is not an `ActivityAuthorizationError` → `.systemError`.
  public init(activityError: any Error) {
    guard let error = activityError as? ActivityAuthorizationError else {
      self = .systemError
      return
    }
    switch error {
    case .denied, .unentitled, .unsupported, .unsupportedTarget: self = .activitiesDisabled
    case .globalMaximumExceeded, .targetMaximumExceeded: self = .systemLimit
    case .visibility: self = .notForeground
    case .attributesTooLarge, .persistenceFailure, .missingProcessIdentifier, .malformedActivityIdentifier,
         .reconnectNotPermitted:
      self = .systemError
    @unknown default: self = .systemError
    }
  }
}
