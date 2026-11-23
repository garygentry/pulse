import Foundation
import PulseKit

/// A host or service coverage classification. Raw values are the AppShell coverage status keys.
public enum CoverageClassification: String, Sendable, CaseIterable {
  case covered, gap, suppressed, unknown

  /// The base status before staleness: covered → ok, gap → warning, suppressed → suppressed, unknown → unknown.
  var baseStatus: TargetStatus {
    CoreIndirections.coverage[rawValue] ?? .unknown
  }
}

/// A present coverage section's non-current availability; `nil` when current or absent.
public enum CoverageStaleness: String, Sendable {
  case stale, unavailable, notConfigured

  /// The staleness for a non-current availability state; `nil` for current. Unknown states read as unavailable.
  init?(_ state: OpenEnum<AvailabilityState>) {
    switch state.resolved {
    case .current: return nil
    case .stale: self = .stale
    case .unavailable: self = .unavailable
    case .notConfigured: self = .notConfigured
    }
  }
}

/// The copy key for a coverage badge: the classification, or, for a covered entity while coverage is not current,
/// `staleCoverage`, `noCoverage` or `coverageOff`.
public enum CoverageLabelKey: String, Sendable {
  case covered, gap, suppressed, unknown, staleCoverage, noCoverage, coverageOff
}

/// The live badge for an estate entity.
public struct EstateLiveStatus: Sendable, Equatable {
  /// suppressed → `.suppressed`; non-current availability → `.unknown`; else the health status (healthy → ok,
  /// unhealthy → critical, unknown or not configured → unknown). Never `.ok` without a current live row.
  public let status: TargetStatus
  /// The availability note when a non-current availability forced `.unknown`; `nil` otherwise.
  public let staleNote: CoverageStaleness?

  init(status: TargetStatus, staleNote: CoverageStaleness?) {
    self.status = status
    self.staleNote = staleNote
  }

  /// Resolves the badge for an entity from its live row (`nil` when the entity has none).
  init(suppressed: Bool, live: EstateTargetState?) {
    if suppressed {
      self.init(status: .suppressed, staleNote: nil)
      return
    }
    guard let live else {
      self.init(status: .unknown, staleNote: .notConfigured)
      return
    }
    if let note = CoverageStaleness(live.availability.state) {
      self.init(status: .unknown, staleNote: note)
      return
    }
    let status: TargetStatus = switch live.state.resolved {
    case .healthy: .ok
    case .unhealthy: .critical
    case .unknown, .notConfigured: .unknown
    }
    self.init(status: status, staleNote: nil)
  }
}
