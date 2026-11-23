import Foundation
import PulseKit

/// What a list area shows. Connection states (stale, unreachable, certificate, unhealthy, incompatible) are not
/// here: the chrome renders them over whichever of these applies.
public enum ContentState: Sendable, Equatable {
  /// No value received yet for the view.
  case loading
  /// Data received, genuinely nothing to list, and the part is current.
  case empty(EmptyReason)
  /// Data exists but the active filters or search hide all of it.
  case filteredEmpty(activeFilterCount: Int)
  /// Rows to show.
  case content

  /// The single decision function every list uses, evaluated in this order:
  /// - `hasValue == false` → `.loading`;
  /// - `visibleCount > 0` → `.content`;
  /// - `totalCount > 0` and `activeFilterCount > 0` → `.filteredEmpty`;
  /// - `totalCount == 0` and `part.isCurrent` → `.empty(reason)`;
  /// - otherwise → `.content`, so the part marker is what shows and no "nothing here" message is ever produced
  ///   for non-current data.
  public static func decide(hasValue: Bool, totalCount: Int, visibleCount: Int, activeFilterCount: Int,
                            part: PartState, reason: EmptyReason) -> ContentState {
    guard hasValue else { return .loading }
    if visibleCount > 0 { return .content }
    if totalCount > 0 && activeFilterCount > 0 { return .filteredEmpty(activeFilterCount: activeFilterCount) }
    if totalCount == 0 && part.isCurrent { return .empty(reason) }
    return .content
  }
}

/// Why a list is empty. Each maps to one string entry in the Monitoring module.
public enum EmptyReason: String, Sendable, Equatable, CaseIterable {
  /// List-screen empty states (Firing, Catalog, Silences, Overview, Inventory, Coverage, Findings).
  case noFiringAlerts, noRules, noSilences, noHosts, noInventory, noCoverageRows, noFindings
  /// Timeline and detail empty states (lanes, alert history, related alerts, signals, checks, target alerts).
  case noLanes, noAlertHistory, noRelatedAlerts, noSignals, noChecks, noTargetAlerts
}
