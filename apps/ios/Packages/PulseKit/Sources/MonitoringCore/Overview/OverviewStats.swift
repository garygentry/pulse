import Foundation
import PulseKit

/// Status totals, one count per effective status.
public struct StatusCounts: Sendable, Equatable, Codable {
  /// Count per effective status.
  public var ok, warning, critical, unknown, suppressed: Int

  public init(ok: Int, warning: Int, critical: Int, unknown: Int, suppressed: Int) {
    self.ok = ok
    self.warning = warning
    self.critical = critical
    self.unknown = unknown
    self.suppressed = suppressed
  }

  /// All zero.
  public static let zero = StatusCounts(ok: 0, warning: 0, critical: 0, unknown: 0, suppressed: 0)

  /// Adds one to the bucket for `status`.
  public mutating func add(_ status: TargetStatus) {
    switch status {
    case .ok: ok += 1
    case .warning: warning += 1
    case .critical: critical += 1
    case .unknown: unknown += 1
    case .suppressed: suppressed += 1
    }
  }
}

/// Firing alerts by known severity. Unknown severities are counted nowhere here.
public struct SeverityCounts: Sendable, Equatable, Codable {
  /// Firing count per known severity.
  public var critical, warning, info: Int

  public init(critical: Int, warning: Int, info: Int) {
    self.critical = critical
    self.warning = warning
    self.info = info
  }
}

/// The coverage stat. Unavailable coverage is never rendered as zero gaps.
public enum CoverageStat: Sendable, Equatable {
  /// Counts exist, qualified by `part` (only `.current` permits an affirmative "0 gaps").
  case available(covered: Int, gaps: Int, extras: Int, part: PartState)
  /// No usable value; `message` is the source message or the pinned fallback copy.
  case unavailable(part: PartState, message: String)
}

/// The engine stat.
public enum EngineStat: Sendable, Equatable {
  /// `ok` is the engine's own verdict; `problems` lists the failing engine checks, qualified by `part`.
  case available(ok: Bool, problems: [String], part: PartState)
  /// No engine value; never rendered as OK.
  case unavailable(part: PartState)
}

/// The Overview stat header.
public struct OverviewStats: Sendable, Equatable {
  /// Host rollup counts, by `EffectiveStatus.of(host.rollupEvidence)`.
  public let hosts: StatusCounts
  /// Service counts, by `EffectiveStatus.of(service.statusEvidence)`.
  public let services: StatusCounts
  /// Firing by known severity over `snapshot.alerts`.
  public let firing: SeverityCounts
  /// `alertCounts.silenced`.
  public let silenced: Int
  /// `alertCounts.inhibited`.
  public let inhibited: Int
  /// The coverage stat.
  public let coverage: CoverageStat
  /// The engine stat.
  public let engine: EngineStat
  /// `PartState(compat: sources.alerts)`; qualifies `firing`, `silenced` and `inhibited`.
  public let alertsPart: PartState
}

/// Estate health for widgets and the Overview header.
public struct EstateHealth: Sendable, Equatable {
  /// The worst effective host rollup, ranked critical > warning > unknown > ok > suppressed; `.unknown` with no
  /// hosts.
  public let worst: TargetStatus
  /// `OverviewSummary.firingCount`.
  public let firingCount: Int
  /// `alertsPart.isCurrent == false` means `firingCount` may not be current.
  public let alertsPart: PartState
}
