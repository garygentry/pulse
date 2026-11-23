import Foundation
import PulseKit

/// Alerts that share a target.
public enum RelatedAlerts {
  /// Other current alerts with exactly the same target (kind and id), server order, excluding the alert itself.
  /// `[]` when the alert has no target.
  public static func related(to alert: ActiveAlert, in alerts: [ActiveAlert]) -> [ActiveAlert] {
    sameTarget(alert.target, in: alerts).filter { $0.fingerprint != alert.fingerprint }
  }

  /// Every alert whose target equals `target`, server order; `[]` for a nil target.
  static func sameTarget(_ target: TargetRef?, in alerts: [ActiveAlert]) -> [ActiveAlert] {
    guard let target else { return [] }
    return alerts.filter { $0.target == target }
  }
}
