import Foundation
import GlanceCore
import PulseKit

/// Why a notification action produced no applied write. Every case is presented as a failure notice; none is silent.
public enum ActionFailure: Sendable, Equatable {
  /// A `WriteOutcome` other than `.applied`/`.alreadyInFlight`, including `.invalid(rule)` and `.notPermitted(.pushOff)`.
  case outcome(WriteOutcome)
  /// Start-up did not finish within `Timing.actionReadinessHold`; nothing was sent.
  case notReady
  /// The payload's alert identity or scope failed validation; nothing was sent.
  case invalidNotification
  /// Silence requested but the payload has no scope (`PushActionScope.Result.ackOnly`); nothing was sent.
  case noScope
}

/// The alert and retry key a failure notice points at.
public struct NoticeTarget: Sendable, Equatable {
  /// Server, validated fingerprint, alert name.
  public var write: AlertWriteTarget
  /// The key detail's Retry reuses.
  public var key: IdempotencyKey

  /// Memberwise.
  public init(write: AlertWriteTarget, key: IdempotencyKey) {
    self.write = write
    self.key = key
  }
}

/// A validated write, ready to send.
struct ActionPlan: Sendable, Equatable {
  /// The action that was chosen.
  let action: GlanceActionID
  /// Where the write goes, and its key.
  let target: NoticeTarget
  /// The write to send.
  let write: AlertWrite
  /// The delivered title, else the alert name, else the fingerprint.
  let alertTitle: String
}
