import Foundation
import PulseKit

/// Estate-wide summaries of one overview snapshot, usable without any screen.
public enum OverviewSummary {
  /// The coverage copy when coverage has no usable value and the source gives no message.
  public static let coverageUnavailableMessage = "Coverage unavailable."

  /// Host and service counts by effective status, firing by known severity, silenced/inhibited counts and the
  /// coverage and engine stats, in the web's semantics.
  public static func stats(_ snapshot: OverviewSnapshotV2) -> OverviewStats {
    var hosts = StatusCounts.zero
    var services = StatusCounts.zero
    for host in snapshot.hosts {
      hosts.add(EffectiveStatus.of(host.rollupEvidence))
      for service in host.services {
        services.add(EffectiveStatus.of(service.statusEvidence))
      }
    }
    var firing = SeverityCounts(critical: 0, warning: 0, info: 0)
    for alert in snapshot.alerts {
      switch alert.severity.known {
      case .critical: firing.critical += 1
      case .warning: firing.warning += 1
      case .info: firing.info += 1
      case nil: break
      }
    }
    return OverviewStats(
      hosts: hosts,
      services: services,
      firing: firing,
      silenced: snapshot.alertCounts.silenced,
      inhibited: snapshot.alertCounts.inhibited,
      coverage: coverageStat(snapshot.coverage),
      engine: engineStat(snapshot.engine),
      alertsPart: PartState(compat: snapshot.sources.alerts)
    )
  }

  /// `snapshot.alerts.count`: every firing alert, including unknown severities. The tab badge source.
  public static func firingCount(_ snapshot: OverviewSnapshotV2) -> Int { snapshot.alerts.count }

  /// The worst effective host rollup by `OverviewGrid.statusRank`; `.unknown` when there are no hosts, so an empty
  /// estate is never reported healthy.
  public static func worstStatus(_ snapshot: OverviewSnapshotV2) -> TargetStatus {
    var best: Int?
    for host in snapshot.hosts {
      let rank = OverviewGrid.statusRank(EffectiveStatus.of(host.rollupEvidence))
      if best.map({ rank < $0 }) ?? true { best = rank }
    }
    guard let best else { return .unknown }
    return OverviewGrid.sortOrder[best]
  }

  /// Worst status, firing count and the alert source's part state together.
  public static func health(_ snapshot: OverviewSnapshotV2) -> EstateHealth {
    EstateHealth(worst: worstStatus(snapshot), firingCount: firingCount(snapshot),
                 alertsPart: PartState(compat: snapshot.sources.alerts))
  }

  private static func coverageStat(_ section: AvailabilitySection<CoverageSummary>) -> CoverageStat {
    let part = PartState(section.availability)
    if let value = section.value, value.covered >= 0, value.gaps >= 0, value.extras >= 0 {
      return .available(covered: value.covered, gaps: value.gaps, extras: value.extras, part: part)
    }
    return .unavailable(part: part, message: section.availability.message ?? coverageUnavailableMessage)
  }

  private static func engineStat(_ section: AvailabilitySection<EngineOverviewSummary>) -> EngineStat {
    let part = PartState(section.availability)
    guard let value = section.value else { return .unavailable(part: part) }
    return .available(ok: value.ok, problems: value.problems ?? [], part: part)
  }
}
