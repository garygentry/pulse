import Foundation
import PulseKit

/// Internal copies of the web's status indirection tables, keyed by the raw wire key. MonitoringCore cannot import
/// AppShell's `StatusTables`, so the app-side parity suite checks these copies against it key by key.
enum CoreIndirections {
  /// The web's `COVERAGE_STATUS`: a host or service coverage classification to its base status.
  static let coverage: [String: TargetStatus] = [
    "covered": .ok,
    "gap": .warning,
    "suppressed": .suppressed,
    "unknown": .unknown,
  ]

  /// The web's `DIFF_STATUS`: a declared-versus-scraped outcome to its base status.
  static let declaredScrape: [String: TargetStatus] = [
    "matched": .ok,
    "missing": .warning,
    "unexpected": .warning,
    "engine": .ok,
    "unknown": .unknown,
  ]
}

extension CoreIndirections {
  /// The web's `SWIM_ROW_STATUS`: a swimlane severity row to the status of a row with firing intervals.
  static let swimRow: [String: TargetStatus] = [
    "critical": .critical,
    "warning": .warning,
    "info": .unknown,
    "unknown": .unknown,
  ]
}
