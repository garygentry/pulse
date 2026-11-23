import Foundation
import PulseKit

/// One declared scrape target of a host with its scrape health.
public struct ScrapeTargetRow: Sendable, Equatable, Identifiable {
  /// `"<job>:<instance>:<index>"`.
  public let id: String
  public let target: ScrapeTarget
  /// ok for up, critical for down, otherwise unknown; never ok when the comparison is not current.
  public let status: TargetStatus
  public let labelKey: ScrapeHealthLabel
}

/// The scrape-health label copy keys.
public enum ScrapeHealthLabel: String, Sendable { case up, down, notDiscovered, unknown }

/// Scrape health per declared host scrape target, from the declared-versus-scraped comparison.
public enum ScrapeHealth {
  /// One row per `host.scrapeTargets`, in declared order. A comparison row matches when its drilldown id is the
  /// host's, its scrape target is the instance and its job is absent or equal (first match wins). A non-current or
  /// absent comparison gives unknown; no matching row or a `missing` one gives not discovered.
  public static func rows(host: EstateHost, payload: EstatePayload) -> [ScrapeTargetRow] {
    let section = payload.declaredVersusScraped
    let comparisons: [DeclaredScrapeComparison]? =
      section.availability.state.known == .current ? section.value : nil
    return host.scrapeTargets.enumerated().map { index, target in
      let (status, label) = health(host: host, target: target, comparisons: comparisons)
      return ScrapeTargetRow(id: "\(target.job):\(target.instance):\(index)", target: target, status: status,
                             labelKey: label)
    }
  }

  private static func health(host: EstateHost, target: ScrapeTarget,
                             comparisons: [DeclaredScrapeComparison]?) -> (TargetStatus, ScrapeHealthLabel) {
    guard let comparisons else { return (.unknown, .unknown) }
    let row = comparisons.first {
      $0.drilldownId == host.drilldownId && $0.scrapeTarget == target.instance && ($0.job == nil || $0.job == target.job)
    }
    guard let row, row.state.rawValue != DeclaredScrapeState.missing.rawValue else { return (.unknown, .notDiscovered) }
    switch row.health?.rawValue {
    case DeclaredScrapeHealth.up.rawValue: return (.ok, .up)
    case DeclaredScrapeHealth.down.rawValue: return (.critical, .down)
    default: return (.unknown, .unknown)
    }
  }
}
