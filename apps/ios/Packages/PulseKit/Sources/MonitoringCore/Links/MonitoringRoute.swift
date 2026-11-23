import Foundation
import PulseKit

/// A validated Monitoring route. Every value has passed `MonitoringRouteGrammar`.
public enum MonitoringRoute: Sendable, Equatable {
  /// `alert?fp=`: 16 lowercase hex characters.
  case alert(fingerprint: String)
  /// `target?kind=&id=`: host or service only.
  case target(TargetKey)
  /// `alerts?tab=&sev=&state=&group=&hs=&family=&ack=&target=`. Filters always replace the section's filters.
  case alerts(tab: AlertsTab, filters: FacetSelection)
  /// `estate?tab=`.
  case estate(tab: EstateTab)
  /// `timeline?range=&sel=`.
  case timeline(range: RangeID, selected: String?)
}

/// A rejected route parameter. Handlers map it to the router's invalid-parameters error.
public struct RouteParameterError: Error, Sendable, Equatable {
  /// The parameter key (`fp`, `kind`, `id`, `tab`, `sev`, …) or `path`. Never the value: that is untrusted input.
  public let name: String

  /// Creates the error for parameter `name`.
  public init(name: String) {
    self.name = name
  }
}

/// Where a push notification's target leads.
public enum PushTargetRoute: Sendable, Equatable {
  /// The foundation's built-in `home` route (Overview root).
  case home
  /// A Monitoring route. Encode it with `MonitoringRouteGrammar.encode` and open it through the router.
  case route(MonitoringRoute)
}
