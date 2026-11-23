import Foundation
import PulseKit

/// The key alert history is matched by: alert name plus target.
public struct AlertLaneKey: Sendable, Hashable {
  /// The alert's `name`.
  public let alertname: String
  /// From `alert.historyRef?.target`; `nil` for an alert with no target, and matching then uses labels only.
  public let target: TargetRef?
  /// The alert's host, service and instance labels and its top-level severity.
  public let labels: LaneLabels

  public init(alertname: String, target: TargetRef?, labels: LaneLabels) {
    self.alertname = alertname
    self.target = target
    self.labels = labels
  }
}

/// Everything alert detail shows apart from history data and live screen state.
public struct AlertDetailModel: Sendable, Equatable {
  /// Whether the alert is in current data.
  public enum Presence: Sendable, Equatable {
    /// In `payload.alerts`.
    case active(ActiveAlert)
    /// Not in current data. `lastSeen` is from memory, or `nil` when opened by a link with nothing known.
    case noLongerActive(lastSeen: ActiveAlert?)
  }

  /// The fingerprint the detail was opened for.
  public let fingerprint: String
  public let presence: Presence
  /// Other current alerts on exactly the same target, server order; empty for an alert with no target.
  public let related: [ActiveAlert]
  /// Silences named by `alert.silencedBy`, in `silencedBy` order.
  public let silences: [ActiveSilence]
  /// `alert.silencedBy` ids not present in `payload.silences`.
  public let missingSilenceCount: Int
  /// `nil` when no alert is known.
  public let routing: RoutingExplanationResult?
  /// `nil` when the alert is unknown or has no history reference: no history section.
  public let historyKey: AlertLaneKey?
  /// The Alertmanager source's part state.
  public let alertsPart: PartState

  public init(fingerprint: String, presence: Presence, related: [ActiveAlert], silences: [ActiveSilence],
              missingSilenceCount: Int, routing: RoutingExplanationResult?, historyKey: AlertLaneKey?,
              alertsPart: PartState) {
    self.fingerprint = fingerprint
    self.presence = presence
    self.related = related
    self.silences = silences
    self.missingSilenceCount = missingSilenceCount
    self.routing = routing
    self.historyKey = historyKey
    self.alertsPart = alertsPart
  }
}

extension AlertDetailModel {
  /// Assembles alert detail from current data and the last-seen memory.
  /// - Parameters:
  ///   - fingerprint: the subject.
  ///   - alerts: the current alerts value, `nil` before any has been applied.
  ///   - alertsPart: passed through unchanged.
  ///   - estate / estatePart: as `RoutingExplanation.explain`.
  ///   - memory: the last-seen alert for this fingerprint, if any.
  public static func build(fingerprint: String, alerts: AlertsPayload?, alertsPart: PartState,
                           estate: EstatePayload?, estatePart: PartState,
                           memory: ActiveAlert?) -> AlertDetailModel {
    let current = alerts?.alerts.first { $0.fingerprint == fingerprint }
    let presence: Presence = current.map(Presence.active) ?? .noLongerActive(lastSeen: memory)
    let subject = current ?? memory
    let related = subject.map { RelatedAlerts.related(to: $0, in: alerts?.alerts ?? []) } ?? []
    let resolution = subject.map { SilenceResolution.resolve($0, silences: alerts?.silences ?? []) }
    let routing = subject.map { RoutingExplanation.explain(alert: $0, estate: estate, estatePart: estatePart) }
    var historyKey: AlertLaneKey?
    if let subject, let ref = subject.historyRef {
      historyKey = AlertLaneKey(
        alertname: subject.name, target: ref.target,
        labels: LaneLabels(alertname: subject.name, host: subject.labels["host"],
                           instance: subject.labels["instance"], service: subject.labels["service"],
                           severity: subject.severity))
    }
    return AlertDetailModel(fingerprint: fingerprint, presence: presence, related: related,
                            silences: resolution?.matched ?? [], missingSilenceCount: resolution?.missingCount ?? 0,
                            routing: routing, historyKey: historyKey, alertsPart: alertsPart)
  }
}
