import Foundation
import PulseKit

/// The two effective-status rules, each pinned under its own parity key.
public enum EffectiveStatus {
  /// The overview rule: suppressed stays suppressed (even with stale evidence); non-current or unknown
  /// availability, or an unknown status, becomes `.unknown`; anything else is kept. Used by Overview cells, target
  /// detail status and Timeline lanes.
  public static func of(_ evidence: TargetStatusEvidence) -> TargetStatus {
    if evidence.status.rawValue == TargetStatus.suppressed.rawValue { return .suppressed }
    guard evidence.availability.state.known == .current, let status = evidence.status.known else { return .unknown }
    return status
  }

  /// The estate rule: stale **and** `.ok` becomes `.unknown`; anything else is kept. Used by Inventory, Coverage
  /// and declared-versus-scraped.
  public static func estate(base: TargetStatus, stale: Bool) -> TargetStatus {
    stale && base == .ok ? .unknown : base
  }
}
