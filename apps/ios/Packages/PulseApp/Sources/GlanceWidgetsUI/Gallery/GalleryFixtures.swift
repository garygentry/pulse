#if DEBUG
import Foundation
import GlanceCore
import PulseKit

/// Deterministic gallery fixture data: a fixed clock, the server nickname "Example", alerts named `ExampleHostDown`
/// etc. and `example.com` hosts. Nothing is read from the contract directory, so the gallery runs without it.
public enum GalleryFixtures {
  /// The fixed instant every gallery state is built at: 2026-01-01T12:00:00Z.
  public static let now = Date(timeIntervalSince1970: 1_767_268_800)
  /// The server nickname.
  public static let serverName = "Example"
  /// The fixture server's key.
  public static let serverKey = GlanceServerKey(UUID(uuidString: "00000000-0000-4000-8000-0000000000e1")!)

  /// Firing alerts in the firing, stale, not-current and unreachable states.
  static let firingCount = 3
  /// Firing alerts in the overflow state: more than the largest family lists, so "+N more" appears.
  static let overflowCount = WidgetListLimits.large + 4
  /// Data age in the stale state (45 min, past the 30 min stale threshold).
  static let staleAge: TimeInterval = 45 * 60
  /// Data age in the unreachable-with-data state.
  static let unreachableAge: TimeInterval = 20 * 60
  /// How long ago the alert source last succeeded in the not-current state.
  static let alertsLastGoodAge: TimeInterval = 10 * 60

  static let alertNames = ["ExampleHostDown", "ExampleDiskFull", "ExampleServiceDegraded", "ExampleCertExpiring",
                           "ExampleHighLatency", "ExampleBackupFailed"]
  static let severities: [OverviewSeverity] = [.critical, .warning, .critical, .info, .warning, .critical]

  static func timestamp(_ ago: TimeInterval) -> WireTimestamp { WireTimestamp(now.addingTimeInterval(-ago)) }

  static func host(_ index: Int) -> String { "host-\(index + 1).example.com" }

  static func alert(_ index: Int) -> OverviewAlertSummary {
    let name = alertNames[index % alertNames.count]
    let round = index / alertNames.count
    return OverviewAlertSummary(
      acked: nil, fingerprint: String(format: "%016x", index + 1), name: round == 0 ? name : "\(name)\(round + 1)",
      severity: OpenEnum(rawValue: severities[index % severities.count].rawValue),
      startsAt: timestamp(TimeInterval(15 + index * 7) * 60), summary: nil,
      target: TargetRef(id: host(index % 4), kind: OpenEnum(rawValue: TargetKind.host.rawValue)))
  }

  static func hostStatus(_ index: Int, status: TargetStatus) -> HostStatus {
    let evidence = TargetStatusEvidence(availability: availability(.current),
                                        status: OpenEnum(rawValue: status.rawValue))
    return HostStatus(activeAlerts: [], addresses: [], checks: [],
                      collectionClass: OpenEnum(rawValue: CollectionClass.managedLinux.rawValue),
                      drilldownId: host(index), grafana: nil, live: true, name: host(index),
                      rollup: OpenEnum(rawValue: status.rawValue), rollupEvidence: evidence, services: [],
                      status: OpenEnum(rawValue: status.rawValue), statusEvidence: evidence, suppressed: nil)
  }

  static func availability(_ state: AvailabilityState) -> DataAvailability {
    DataAvailability(lastGoodAt: nil, message: nil, source: .known(.renderedEstate),
                     state: OpenEnum(rawValue: state.rawValue))
  }

  /// An overview with `alerts` firing alerts. Hosts are all ok with nothing firing, otherwise one is critical.
  static func overview(alerts count: Int, alertsOK: Bool = true, fetchedAgo: TimeInterval = 0) -> OverviewSnapshotV2 {
    let generated = timestamp(fetchedAgo)
    let lastSuccess = alertsOK ? generated : timestamp(fetchedAgo + alertsLastGoodAge)
    let alertsSource = SourceHealthCompat(error: nil, lastSuccess: lastSuccess, ok: alertsOK)
    let okSource = SourceHealthCompat(error: nil, lastSuccess: generated, ok: true)
    let section = availability(.current)
    let hosts = (0..<4).map { hostStatus($0, status: count > 0 && $0 == 0 ? .critical : .ok) }
    return OverviewSnapshotV2(
      alertCounts: AlertCounts(firing: count, inhibited: 0, silenced: 0), alerts: (0..<count).map(alert),
      appVersion: "1.0.0", coverage: AvailabilitySection(availability: section, value: nil),
      engine: AvailabilitySection(availability: section, value: nil),
      estate: OverviewEstate(name: serverName, timezone: "UTC", tzFallback: false),
      generatedAt: generated, hosts: hosts, recentChecks: [], signals: [],
      sources: OverviewSources(alerts: alertsSource, checks: okSource, metrics: okSource))
  }

  /// A snapshot for the fixture server. `alerts == nil` means no values were ever fetched.
  static func snapshot(alerts count: Int?, alertsOK: Bool = true, fetchedAgo: TimeInterval = 0,
                       error: GlanceFetchError? = nil) -> GlanceSnapshot {
    GlanceSnapshot(server: serverKey, fetchedAt: count == nil ? nil : now.addingTimeInterval(-fetchedAgo),
                   lastAttemptAt: now,
                   overview: count.map { overview(alerts: $0, alertsOK: alertsOK, fetchedAgo: fetchedAgo) },
                   lastError: error, writer: .widget)
  }
}
#endif
