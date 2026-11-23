import MonitoringCore
import SwiftUI

/// Registers the one Monitoring destination type on a section's NavigationStack. Every section root
/// (`OverviewRoot`, `AlertsRoot`, `EstateRoot`, `TimelineRoot`) applies it exactly once, at its root view, so router
/// paths and in-app links resolve in every section. Detail views never reapply it: registering the same type twice in
/// one stack is a SwiftUI runtime warning.
struct MonitoringDestinationModifier: ViewModifier {
  func body(content: Content) -> some View {
    content.navigationDestination(for: MonitoringDestination.self) { destination in
      MonitoringDestinationView(destination)
    }
  }
}

/// The view a `MonitoringDestination` opens. Shared by the type-based registration and Timeline's item-based push,
/// so both render identically.
struct MonitoringDestinationView: View {
  let destination: MonitoringDestination

  init(_ destination: MonitoringDestination) { self.destination = destination }

  var body: some View {
    switch destination {
    case .alert(let fingerprint): AlertDetailView(fingerprint: fingerprint)
    case .target(let key): TargetDetailView(key: key)
    }
  }
}

extension View {
  /// `.modifier(MonitoringDestinationModifier())`.
  func monitoringDestinations() -> some View { modifier(MonitoringDestinationModifier()) }
}
