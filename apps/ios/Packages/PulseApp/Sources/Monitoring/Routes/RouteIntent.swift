import AppShell
import MonitoringCore
import PulseKit

/// List-route parameters, carried through `MonitoringRouteInbox` because route handlers cannot reach the session.
public enum RouteIntent: Sendable, Equatable {
  /// Replace `alertsTab` and `alertFilters`.
  case alerts(tab: AlertsTab, filters: FacetSelection)
  /// Replace `estateTab`.
  case estate(tab: EstateTab)
  /// Replace `timelineRange`, resume live mode, and scroll to and highlight `selected` (a target ref) if present.
  case timeline(range: RangeID, selected: String?)

  /// The section the intent applies to.
  public var section: AppSection {
    switch self {
    case .alerts: .alerts
    case .estate: .estate
    case .timeline: .timeline
    }
  }
}
