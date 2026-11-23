import Foundation
import PulseKit
import PulseMock
import Testing
@testable import MonitoringCore

/// Timeline and alert-history fixtures plus small synthetic values for the Timeline unit suites.
enum TimelineBuilders {
  /// The decoded response fixture of `operation` for `scenario`.
  static func fixture<T: Decodable>(_ operation: ContractOperation, _ scenario: String, as type: T.Type) throws -> T {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: operation.rawValue, kind: .response, scenario: scenario)
    return try JSONDecoder().decode(type, from: catalog.data(for: entry))
  }

  /// Every accepted alert-history response fixture, by scenario.
  static func historyAlertFixtures() throws -> [(scenario: String, payload: IntervalHistoryPayload)] {
    let catalog = try FixtureCatalog.locate()
    return try catalog.entries()
      .filter { $0.operation == ContractOperation.alertHistory.rawValue && $0.kind == .known(.response) && $0.expect == .accept }
      .map { ($0.scenario, try JSONDecoder().decode(IntervalHistoryPayload.self, from: catalog.data(for: $0))) }
  }

  static func ref(_ kind: String, _ id: String) -> TargetRef { TargetRef(id: id, kind: OpenEnum(rawValue: kind)) }

  /// An ISO timestamp for epoch seconds `t`.
  static func iso(_ t: Double) -> String {
    Date(timeIntervalSince1970: t).formatted(Date.ISO8601FormatStyle())
  }

  static func interval(_ start: Double, _ end: Double) -> StatusInterval {
    StatusInterval(end: iso(end), provenance: .known(.vmalert), start: iso(start), state: .known(.firing))
  }

  static func lane(_ id: String, alertname: String = "Alert", severity: String = "critical",
                   attribution: String = "matched", target: TargetRef?, intervals: [(Double, Double)]) -> AlertHistoryLane {
    AlertHistoryLane(alertname: alertname, attribution: OpenEnum(rawValue: attribution), id: id,
                     intervals: intervals.map { interval($0.0, $0.1) },
                     labels: LaneLabels(alertname: alertname, host: nil, instance: nil, service: nil, severity: severity),
                     provenance: "vmalert", severity: OpenEnum(rawValue: severity), target: target)
  }

  static func payload(_ lanes: [AlertHistoryLane], fetchedAt: Double = 10_000) -> IntervalHistoryPayload {
    IntervalHistoryPayload(effectiveStepSeconds: 60, fetchedAt: iso(fetchedAt), lanes: lanes,
                           operation: ContractOperation.alertHistory.rawValue, range: .known(.h1), stale: false,
                           target: nil, unit: "state")
  }

  static func window(_ start: Double, _ end: Double) -> DateInterval {
    DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
  }

  static func target(_ kind: String, _ id: String, parent: TargetRef? = nil, queryIds: [String] = [],
                     ranges: [String] = []) -> TimelineTarget {
    TimelineTarget(name: id, parent: parent, queryIds: queryIds.map(OpenEnum.init(rawValue:)),
                   ranges: ranges.map(OpenEnum.init(rawValue:)), target: ref(kind, id))
  }

  static func timeline(targets: [TimelineTarget] = [], endpoints: [String] = [],
                       domains: [TimelineDomain] = []) -> TimelinePayload {
    TimelinePayload(alertHistory: TimelineAlertHistory(provenance: "vmalert", ranges: [.known(.h1)]),
                    checkHistory: TimelineCheckHistory(endpoints: endpoints, provenance: "gatus"),
                    domains: domains, generatedAt: "2026-01-01T00:00:00Z", targets: targets)
  }

  /// A two-host tree: `web01` with service `svc:web01/nginx`, and `db01` with no services.
  static func tree() -> LaneTree {
    let overview = OverviewBuilders.snapshot(hosts: [
      OverviewBuilders.host("web01", services: [OverviewBuilders.service("svc:web01/nginx")]),
      OverviewBuilders.host("db01"),
    ])
    return LaneTree.build(overview: overview, timeline: nil)
  }
}
