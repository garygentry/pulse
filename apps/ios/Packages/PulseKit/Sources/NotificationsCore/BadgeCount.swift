import Foundation
import PulseKit

/// The app badge recomputed from an alerts read, reproducing the server's badge rule.
public enum BadgeCount {
  /// The server's heartbeat alert name, excluded from the count. Matched literally and case-sensitively.
  public static let heartbeatAlertName = "DeadMansSwitch"

  /// The corrected app badge. `nil` (leave the badge unchanged) unless `payload.alertmanager.state` is
  /// `.known(.current)`; the client gate is stricter than the server's, so an unknown availability never sets a
  /// badge. Otherwise the number of alerts whose state is `.known(.firing)` (an unknown state is not counted, although
  /// it displays as firing) and whose name is not `heartbeatAlertName`, capped at `PushLimits.badgeAlertCap`.
  /// The rule-aware heartbeat detection of the Alerts screen is deliberately not used: the server matches the literal
  /// name only, so a dead-man's-switch rule under another name is counted.
  public static func corrected(from payload: AlertsPayload) -> Int? {
    guard payload.alertmanager.state == .known(.current) else { return nil }
    var count = 0
    for alert in payload.alerts where alert.state == .known(.firing) && alert.name != heartbeatAlertName {
      count += 1
      if count == PushLimits.badgeAlertCap { break }
    }
    return count
  }
}
