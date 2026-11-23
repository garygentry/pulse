import Foundation
import PulseKit
@testable import MonitoringCore

/// Synthetic estate, overview and timeline values for the target-detail suites.
enum DetailBuilders {
  static let provenance = Provenance(col: 1, file: "estate/hosts.yaml", line: 1, path: "hosts[0]")

  static func estateHost(_ name: String, id: String? = nil, scrapeTargets: [ScrapeTarget] = [],
                         suppressed: EstateSuppression? = nil) -> EstateHost {
    EstateHost(addresses: [], artifacts: [], collectionClass: .known(.excluded), detail: .excluded,
               drilldownId: id ?? "host:" + name, expectedChurn: false, name: name, provenance: provenance,
               scrapeIntervalClass: nil, scrapeTargets: scrapeTargets, suppressed: suppressed)
  }

  static func estateService(_ id: String, host: String, ingressUrl: String? = nil,
                            suppressed: EstateSuppression? = nil) -> EstateService {
    EstateService(alerts: [], artifacts: [], backupFreshness: nil, deepHealth: false, deepHealthDetail: nil,
                  drilldownId: id, gatusEndpoints: [], host: host, ingressUrl: ingressUrl, kind: "http",
                  managed: true, name: id, provenance: provenance, suppressed: suppressed)
  }

  /// The typical estate payload with its model's hosts and services (and optionally comparisons) replaced.
  static func estate(hosts: [EstateHost] = [], services: [EstateService] = [], liveTargets: [EstateTargetState] = [],
                     comparisons: [DeclaredScrapeComparison]? = nil, comparisonState: String = "current")
    throws -> EstatePayload {
    let base = try EstateBuilders.fixture("typical")
    let model = base.estate
    return EstatePayload(
      coverage: base.coverage,
      declaredVersusScraped: AvailabilitySection(availability: OverviewBuilders.availability(comparisonState),
                                                 value: comparisons),
      estate: WebEstateModel(bundleId: model.bundleId, channels: model.channels, estate: model.estate,
                             formatVersion: model.formatVersion, hosts: hosts, routingOverrides: model.routingOverrides,
                             services: services, suppressions: model.suppressions),
      findings: base.findings, generatedAt: base.generatedAt, liveTargets: liveTargets)
  }

  /// `snapshot` with its signals replaced.
  static func withSignals(_ snapshot: OverviewSnapshotV2, _ signals: [LiveSignal]) -> OverviewSnapshotV2 {
    OverviewSnapshotV2(alertCounts: snapshot.alertCounts, alerts: snapshot.alerts, appVersion: snapshot.appVersion,
                       coverage: snapshot.coverage, engine: snapshot.engine, estate: snapshot.estate,
                       generatedAt: snapshot.generatedAt, hosts: snapshot.hosts, recentChecks: snapshot.recentChecks,
                       signals: signals, sources: snapshot.sources)
  }

  static func signal(_ id: String, target: TargetRef, value: JSONScalar = .number(1), state: String = "current")
    -> LiveSignal {
    LiveSignal(availability: OverviewBuilders.availability(state), id: id, label: id, target: target,
               unit: .known(.percent), value: value)
  }

  static func check(_ endpoint: String, success: Bool = true) -> OverviewCheckResult {
    OverviewCheckResult(endpoint: endpoint, lastEvaluatedAt: "2026-01-01T00:00:00Z", responseTimeMs: 12,
                        success: success)
  }

  /// `host` with its alerts, checks, grafana link or services replaced.
  static func host(_ host: HostStatus, alerts: [OverviewAlertSummary]? = nil, checks: [OverviewCheckResult]? = nil,
                   grafana: GrafanaLink? = nil, services: [ServiceStatus]? = nil) -> HostStatus {
    HostStatus(activeAlerts: alerts ?? host.activeAlerts, addresses: host.addresses, checks: checks ?? host.checks,
               collectionClass: host.collectionClass, drilldownId: host.drilldownId, grafana: grafana ?? host.grafana,
               live: host.live, name: host.name, rollup: host.rollup, rollupEvidence: host.rollupEvidence,
               services: services ?? host.services, status: host.status, statusEvidence: host.statusEvidence,
               suppressed: host.suppressed)
  }

  /// `service` with its checks or ingress replaced.
  static func service(_ service: ServiceStatus, checks: [OverviewCheckResult]? = nil, ingressUrl: String? = nil)
    -> ServiceStatus {
    ServiceStatus(activeAlerts: service.activeAlerts, checks: checks ?? service.checks, deepHealth: service.deepHealth,
                  drilldownId: service.drilldownId, grafana: service.grafana, host: service.host,
                  ingressUrl: ingressUrl ?? service.ingressUrl, live: service.live, managed: service.managed,
                  name: service.name, status: service.status, statusEvidence: service.statusEvidence,
                  suppressed: service.suppressed)
  }
}
