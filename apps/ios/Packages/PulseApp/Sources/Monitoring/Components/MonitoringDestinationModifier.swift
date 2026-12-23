import ConnectionStore
import MonitoringCore
import SwiftUI

/// Registers the one Monitoring destination type on a section's NavigationStack. `MonitoringHost` applies it exactly
/// once per section, outside anything that a server switch rebuilds, so router paths and in-app links resolve in every
/// section at any time. Section roots and detail views never reapply it: registering the same type twice in one stack
/// is a SwiftUI runtime warning.
struct MonitoringDestinationModifier: ViewModifier {
  func body(content: Content) -> some View {
    content.navigationDestination(for: MonitoringDestination.self) { destination in
      MonitoringDestinationView(destination)
    }
  }
}

/// The view a `MonitoringDestination` opens. Shared by the type-based registration and Timeline's item-based push,
/// so both render identically.
///
/// It follows the active server itself: a detail pushed together with a server switch covers the section root, and
/// SwiftUI does not run a covered root's task, so the root's host alone could leave the detail without a session.
struct MonitoringDestinationView: View {
  @Environment(ConnectionStore.self) private var store
  @Environment(MonitoringCoordinator.self) private var coordinator
  let destination: MonitoringDestination

  init(_ destination: MonitoringDestination) { self.destination = destination }

  var body: some View {
    Group {
      switch destination {
      case .alert(let fingerprint): AlertDetailView(fingerprint: fingerprint)
      case .target(let key): TargetDetailView(key: key)
      }
    }
    .task(id: store.active?.id) { await coordinator.activeServerChanged() }
  }
}

extension View {
  /// `.modifier(MonitoringDestinationModifier())`.
  func monitoringDestinations() -> some View { modifier(MonitoringDestinationModifier()) }
}
