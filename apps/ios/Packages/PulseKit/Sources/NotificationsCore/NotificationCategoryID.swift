import Foundation
import PulseKit

/// The registered notification category identifiers. These identifiers are an exposed contract: other features attach
/// actions to these exact identifiers without renaming or re-registering them. No category carries an action yet.
public enum NotificationCategoryID: String, CaseIterable, Sendable, Hashable {
  /// A firing alert.
  case alertFiring = "PULSE_ALERT_FIRING"
  /// A resolved alert. Shares the collapse identity of its firing notification.
  case alertResolved = "PULSE_ALERT_RESOLVED"
  /// A group summary.
  case alertSummary = "PULSE_ALERT_SUMMARY"
  /// `pulse push test`.
  case test = "PULSE_TEST"

  /// The registered identifier for a payload's `aps.category`. `nil` when the payload has no category or an unknown
  /// one: the notification is then shown with no category and routed by its target.
  ///
  /// A hand-written switch rather than `init(rawValue:)`, so renaming a case on either side breaks compilation instead
  /// of silently returning `nil`.
  public init?(_ category: OpenEnum<PushCategory>?) {
    guard let known = category?.known else { return nil }
    switch known {
    case .alertFiring: self = .alertFiring
    case .alertResolved: self = .alertResolved
    case .alertSummary: self = .alertSummary
    case .test: self = .test
    }
  }
}
