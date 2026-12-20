import Foundation
import PulseKit

/// Builds the first local `AlertActivityState` for a followed alert, and the content after an applied ack. The server
/// replaces it with its own state at the next push, and uses the same status precedence. Pure.
public enum AlertActivityStateBuilder {
  /// - Parameters:
  ///   - alert: the alert as last read from `/api/alerts`.
  ///   - silences: the same read's `silences`, used for `silencedUntil`.
  ///   - fallbackSilencedUntil: used when the alert is silenced but no matching active silence is in `silences`
  ///     (for example after an ack re-read that carries no silences).
  /// - Returns: status by precedence silenced > acknowledged > firing (inhibited and unknown states read as firing).
  ///   `resolvedAt` is always nil: an active alert is never resolved.
  public static func state(for alert: ActiveAlert, silences: [ActiveSilence],
                           fallbackSilencedUntil: WireTimestamp? = nil) -> AlertActivityState {
    let silenced = alert.state.known == .silenced || !alert.silencedBy.isEmpty
    let status: AlertActivityStatus =
      if silenced { .silenced } else if alert.ack != nil { .acknowledged } else { .firing }
    return AlertActivityState(status: .known(status), name: alert.name, severity: alert.severity,
                              target: alert.target, startsAt: alert.startsAt, ackBy: alert.ack?.by,
                              ackAt: alert.ack?.at,
                              silencedUntil: silencedUntil(alert, silences: silences,
                                                           fallback: fallbackSilencedUntil),
                              resolvedAt: nil)
  }

  /// The greatest `endsAt` of the active silences named in `alert.silencedBy`; else `fallback` when the alert's state
  /// is silenced; else nil.
  static func silencedUntil(_ alert: ActiveAlert, silences: [ActiveSilence],
                            fallback: WireTimestamp?) -> WireTimestamp? {
    let ids = Set(alert.silencedBy)
    var best: (stamp: WireTimestamp, date: Date)?
    for silence in silences where ids.contains(silence.id) && silence.state.known == .active {
      guard let date = silence.endsAt.date else { continue }
      if let current = best, current.date >= date { continue }
      best = (silence.endsAt, date)
    }
    if let best { return best.stamp }
    return alert.state.known == .silenced ? fallback : nil
  }
}
