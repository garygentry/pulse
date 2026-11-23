import Foundation
import PulseKit

/// The alert-history lanes shown on alert detail.
public enum AlertLaneMatch: Sendable, Equatable {
  /// No own lane in the payload: "No matching history".
  case none
  /// One or more own lanes, payload order.
  case lanes([AlertHistoryLane])
}

/// Matches alert-history lanes to one alert by name, severity, host, service and instance labels, and target.
public enum AlertLaneMatching {
  /// Every own lane of the alert, in payload order; `.none` when there is none.
  public static func lanes(for key: AlertLaneKey, in payload: IntervalHistoryPayload) -> AlertLaneMatch {
    let own = payload.lanes.filter { isOwnLane($0, key: key) }
    return own.isEmpty ? .none : .lanes(own)
  }

  /// A lane is the alert's own lane when its alertname, severity, host, service and instance labels equal the key's
  /// (an absent label equals only an absent label) and, when both the key and the lane carry a target, the targets
  /// are equal.
  public static func isOwnLane(_ lane: AlertHistoryLane, key: AlertLaneKey) -> Bool {
    let l = lane.labels
    guard l.alertname == key.alertname, l.severity == key.labels.severity, l.host == key.labels.host,
          l.service == key.labels.service, l.instance == key.labels.instance
    else { return false }
    if let keyTarget = key.target, let laneTarget = lane.target { return keyTarget == laneTarget }
    return true
  }

  /// Every lane ordered own, then matched attribution, then the rest, stable within each group (the web's order for
  /// a target-scoped payload). Used only to pin that order.
  static func ordered(_ payload: IntervalHistoryPayload, for key: AlertLaneKey) -> [AlertHistoryLane] {
    func rank(_ lane: AlertHistoryLane) -> Int {
      if isOwnLane(lane, key: key) { return 0 }
      return lane.attribution.known == .matched ? 1 : 2
    }
    return payload.lanes.enumerated()
      .sorted { a, b in
        let ra = rank(a.element), rb = rank(b.element)
        return ra != rb ? ra < rb : a.offset < b.offset
      }
      .map(\.element)
  }
}
