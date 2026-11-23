import Foundation
import PulseKit
import PulseMock
import Testing

/// Overview fixtures and small synthetic overview values for the Overview unit suites.
enum OverviewBuilders {
  /// The overview response fixture for `scenario`, decoded.
  static func fixture(_ scenario: String) throws -> OverviewSnapshotV2 {
    try JSONDecoder().decode(OverviewSnapshotV2.self, from: fixtureData(scenario))
  }

  /// The overview response fixture for `scenario`, edited as a JSON object, then decoded.
  static func edited(_ scenario: String, _ edit: (inout [String: Any]) -> Void) throws -> OverviewSnapshotV2 {
    var object = try #require(JSONSerialization.jsonObject(with: fixtureData(scenario)) as? [String: Any])
    edit(&object)
    let data = try JSONSerialization.data(withJSONObject: object)
    return try JSONDecoder().decode(OverviewSnapshotV2.self, from: data)
  }

  private static func fixtureData(_ scenario: String) throws -> Data {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.overview.rawValue, kind: .response, scenario: scenario)
    return try catalog.data(for: entry)
  }

  static func availability(_ state: String = "current", lastGoodAt: String? = nil,
                           message: String? = nil) -> DataAvailability {
    DataAvailability(lastGoodAt: lastGoodAt, message: message, source: .known(.renderedEstate),
                     state: OpenEnum(rawValue: state))
  }

  static func evidence(_ status: String, state: String = "current") -> TargetStatusEvidence {
    TargetStatusEvidence(availability: availability(state), status: OpenEnum(rawValue: status))
  }

  static func service(_ id: String, host: String = "web01", status: String = "ok",
                      suppressed: OverviewSuppression? = nil) -> ServiceStatus {
    ServiceStatus(activeAlerts: [], checks: [], deepHealth: false, drilldownId: id, grafana: nil, host: host,
                  ingressUrl: nil, live: nil, managed: true, name: id, status: OpenEnum(rawValue: status),
                  statusEvidence: evidence(status), suppressed: suppressed)
  }

  static func host(_ name: String, id: String? = nil, collectionClass: String = "managed-linux",
                   status: String = "ok", rollup: String? = nil, services: [ServiceStatus] = [],
                   suppressed: OverviewSuppression? = nil) -> HostStatus {
    let rollup = rollup ?? status
    return HostStatus(activeAlerts: [], addresses: [], checks: [], collectionClass: OpenEnum(rawValue: collectionClass),
                      drilldownId: id ?? "host:" + name, grafana: nil, live: nil, name: name,
                      rollup: OpenEnum(rawValue: rollup), rollupEvidence: evidence(rollup),
                      services: services, status: OpenEnum(rawValue: status), statusEvidence: evidence(status),
                      suppressed: suppressed)
  }

  static func alert(_ fingerprint: String, severity: String = "critical", acked: Bool? = nil) -> OverviewAlertSummary {
    OverviewAlertSummary(acked: acked, fingerprint: fingerprint, name: "Alert" + fingerprint,
                         severity: OpenEnum(rawValue: severity), startsAt: "2026-01-01T00:00:00Z",
                         summary: nil, target: nil)
  }

  static func source(ok: Bool, lastSuccess: String?) -> SourceHealthCompat {
    SourceHealthCompat(error: ok ? nil : "down", lastSuccess: lastSuccess, ok: ok)
  }

  static func snapshot(hosts: [HostStatus] = [], alerts: [OverviewAlertSummary] = [],
                       alertSource: SourceHealthCompat = source(ok: true, lastSuccess: "2026-01-01T00:00:00Z"))
    -> OverviewSnapshotV2 {
    OverviewSnapshotV2(
      alertCounts: AlertCounts(firing: alerts.count, inhibited: 0, silenced: 0), alerts: alerts, appVersion: "1",
      coverage: AvailabilitySection(availability: availability(), value: nil),
      engine: AvailabilitySection(availability: availability(), value: nil),
      estate: OverviewEstate(name: "Example", timezone: "UTC", tzFallback: false),
      generatedAt: "2026-01-01T00:00:00Z", hosts: hosts, recentChecks: [], signals: [],
      sources: OverviewSources(alerts: alertSource, checks: alertSource, metrics: alertSource))
  }
}
