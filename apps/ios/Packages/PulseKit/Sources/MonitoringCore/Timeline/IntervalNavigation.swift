import Foundation
import PulseKit

/// Where tapping an alert interval goes.
public enum IntervalTarget: Sendable, Equatable {
  /// Exactly one current alert matches: open its detail.
  case alertDetail(fingerprint: String)
  /// Zero or several match: the filtered Firing tab, as the web's `swimIntervalHref`.
  case firing(FacetSelection)
}

/// Swimlane interval taps: the one current alert behind an interval, or the filtered Firing tab.
public enum IntervalNavigation {
  /// Where tapping `interval` goes.
  ///
  /// The interval's lane is looked up in `payload` by `interval.laneID`. Current `alerts` (server order) match it
  /// when the name, severity and the `host`/`service`/`instance` labels equal the lane's labels (an absent label
  /// equals `nil`) and, when both the alert's history target and the lane's target are known, those are equal.
  /// Exactly one match opens that alert; zero, several or a missing lane fall back to `firingSelection(for:)`.
  public static func target(for interval: SwimInterval, in payload: IntervalHistoryPayload,
                            alerts: [ActiveAlert]) -> IntervalTarget {
    guard let lane = payload.lanes.first(where: { $0.id == interval.laneID }) else {
      return .firing(firingSelection(for: interval))
    }
    var match: ActiveAlert?
    for alert in alerts where isOwnLane(alert, lane) {
      guard match == nil else { return .firing(firingSelection(for: interval)) }
      match = alert
    }
    guard let match else { return .firing(firingSelection(for: interval)) }
    return .alertDetail(fingerprint: match.fingerprint)
  }

  /// The Firing-tab filter for an interval with no single matching alert (web `swimIntervalHref`): the interval's
  /// target as a host/service value (endpoints prefixed `endpoint:`), else its severity.
  static func firingSelection(for interval: SwimInterval) -> FacetSelection {
    if let target = interval.target {
      return FacetSelection(values: [.hostService: [target.canonicalRef]])
    }
    return FacetSelection(values: [.severity: [interval.severity.rawValue]])
  }

  /// The alert's canonical tuple equals the lane's labels, and the targets agree when both are known.
  private static func isOwnLane(_ alert: ActiveAlert, _ lane: AlertHistoryLane) -> Bool {
    let labels = lane.labels
    guard alert.name == labels.alertname,
          alert.severity == labels.severity,
          alert.labels["host"] == labels.host,
          alert.labels["service"] == labels.service,
          alert.labels["instance"] == labels.instance
    else { return false }
    if let alertTarget = alert.historyRef?.target, let laneTarget = lane.target {
      return alertTarget == laneTarget
    }
    return true
  }
}
