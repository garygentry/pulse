import AppShell
import ConnectionStore
import Foundation
import SwiftUI

/// Composition entry point, called once by the app.
@MainActor
public enum MonitoringModule {
  #if DEBUG
  /// Registers the four sections (Alerts with its badge), the five routes and the preferences removal participant,
  /// and returns the coordinator for `.environment` injection. Performs no I/O and starts no task.
  ///
  /// - Parameter debugTimelinePausedOffset: Debug only. When set, every new session's Timeline starts paused this far
  ///   in the past.
  public static func install(store: ConnectionStore, sections: SectionRegistry, routes: RouteRegistry,
                             router: Router, debugTimelinePausedOffset: Duration? = nil) -> MonitoringCoordinator {
    let coordinator = build(store: store, sections: sections, routes: routes)
    coordinator.debugTimelinePausedOffset = debugTimelinePausedOffset
    return coordinator
  }
  #else
  /// Registers the four sections (Alerts with its badge), the five routes and the preferences removal participant,
  /// and returns the coordinator for `.environment` injection. Performs no I/O and starts no task.
  public static func install(store: ConnectionStore, sections: SectionRegistry, routes: RouteRegistry,
                             router: Router) -> MonitoringCoordinator {
    build(store: store, sections: sections, routes: routes)
  }
  #endif

  private static func build(store: ConnectionStore, sections: SectionRegistry,
                            routes: RouteRegistry) -> MonitoringCoordinator {
    let coordinator = MonitoringCoordinator(store: store)
    // Placeholder roots: the section screens replace each `SectionPlaceholderView` as they land.
    sections.register(.overview) {
      MonitoringHost(section: .overview) { _ in SectionPlaceholderView(.overview) }
    }
    sections.register(.alerts, badge: { [coordinator] in coordinator.session?.badgeCount }) {
      MonitoringHost(section: .alerts) { _ in SectionPlaceholderView(.alerts) }
    }
    sections.register(.estate) {
      MonitoringHost(section: .estate) { _ in SectionPlaceholderView(.estate) }
    }
    sections.register(.timeline) {
      MonitoringHost(section: .timeline) { _ in SectionPlaceholderView(.timeline) }
    }
    MonitoringRoutes.register(in: routes)
    store.register(removalParticipant: PreferencesRemovalParticipant(defaults: { .standard }))
    return coordinator
  }
}
