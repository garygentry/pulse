import Foundation
import MonitoringCore
import PulseKit
@testable import GlanceCore

/// Overviews with alerts, and one value of every `WidgetState`, for the presentation and list suites.
enum PresentationBuilders {
  typealias B = SnapshotBuilders
  typealias W = WidgetStateBuilders

  static func alert(_ index: Int, severity: String = "critical") -> OverviewAlertSummary {
    OverviewAlertSummary(acked: nil, fingerprint: String(format: "%016x", index), name: "Alert\(index)",
                         severity: OpenEnum(rawValue: severity), startsAt: "2026-01-01T00:00:00Z", summary: nil,
                         target: nil)
  }

  /// An overview with `count` firing alerts and the alert source `ok` as given.
  static func overview(alerts count: Int, alertsOK: Bool = true) -> OverviewSnapshotV2 {
    let base = W.overview(alertsOK: alertsOK)
    return OverviewSnapshotV2(
      alertCounts: base.alertCounts, alerts: (0..<count).map { alert($0) }, appVersion: base.appVersion,
      coverage: base.coverage, engine: base.engine, estate: base.estate, generatedAt: base.generatedAt,
      hosts: base.hosts, recentChecks: base.recentChecks, signals: base.signals, sources: base.sources)
  }

  static func snap(alerts count: Int, alertsOK: Bool = true, error: GlanceFetchError? = nil) -> GlanceSnapshot {
    W.snap(fetched: 0, overview: overview(alerts: count, alertsOK: alertsOK), error: error)
  }

  static let noValues = W.snap(fetched: nil, overview: nil, error: .unreachable)

  /// One of each `WidgetState` shape, labelled.
  static var everyState: [(String, WidgetState)] {
    [("notSetUp", .notSetUp), ("serverRemoved", .serverRemoved), ("loading", .loading),
     ("incompatible", .incompatible), ("unreachable(nil)", .unreachable(last: nil)),
     ("unreachable(no values)", .unreachable(last: noValues)),
     ("unreachable(values)", .unreachable(last: snap(alerts: 2, error: .timeout))),
     ("alertDataNotCurrent(at)", .alertDataNotCurrent(snap(alerts: 1, alertsOK: false), lastGood: .at(B.t0))),
     ("alertDataNotCurrent(never)", .alertDataNotCurrent(snap(alerts: 0, alertsOK: false), lastGood: .never)),
     ("stale", .stale(snap(alerts: 3))), ("current(empty)", .current(snap(alerts: 0))),
     ("current(rows)", .current(snap(alerts: 2)))]
  }
}
