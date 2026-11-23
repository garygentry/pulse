import Foundation
import PulseKit

/// A normalised alert severity. Its raw values equal the shell's alert-severity key, so the screens convert with
/// `rawValue`.
public enum SeverityKey: String, Sendable, Hashable, CaseIterable, Codable {
  /// The web's three known severities, plus `unknown` for every other string.
  case critical, warning, info, unknown

  /// The web's `alertSeverityOf`: an exact, case-sensitive match with no trimming. `"critical"`, `"warning"` and
  /// `"info"` map to themselves; every other string (including `"Critical"`, `" info"` and empty) is `.unknown`.
  public static func normalise(_ raw: String) -> SeverityKey {
    switch raw {
    case "critical": .critical
    case "warning": .warning
    case "info": .info
    default: .unknown
    }
  }

  /// From an overview summary's severity; an unknown raw value → `.unknown`.
  public init(_ overview: OpenEnum<OverviewSeverity>) {
    self = overview.known.flatMap { SeverityKey(rawValue: $0.rawValue) } ?? .unknown
  }

  /// From a history lane's severity; `.unknown` and any unknown raw value → `.unknown`.
  public init(_ history: OpenEnum<HistorySeverity>) {
    self = history.known.flatMap { SeverityKey(rawValue: $0.rawValue) } ?? .unknown
  }
}
