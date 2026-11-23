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
    registerSections(in: sections, coordinator: coordinator)
    MonitoringRoutes.register(in: routes)
    store.register(removalParticipant: PreferencesRemovalParticipant(defaults: { .standard }))
    return coordinator
  }

  /// Registers the four section roots; Alerts carries the tab badge, which follows the session's Overview firing
  /// count. Sections still showing `SectionPlaceholderView` get their screens as those land.
  static func registerSections(in sections: SectionRegistry, coordinator: MonitoringCoordinator) {
    sections.register(.overview) { overviewRoot() }
    sections.register(.alerts, badge: { [coordinator] in coordinator.session?.badgeCount }) { alertsRoot() }
    sections.register(.estate) { estateRoot() }
    sections.register(.timeline) {
      MonitoringHost(section: .timeline) { _ in SectionPlaceholderView(.timeline) }
    }
  }

  /// The registered Alerts root.
  static func alertsRoot() -> some View {
    MonitoringHost(section: .alerts) { _ in AlertsRoot() }
  }

  /// The registered Estate root.
  static func estateRoot() -> some View {
    MonitoringHost(section: .estate) { _ in EstateRoot() }
  }

  /// The registered Overview root.
  static func overviewRoot() -> some View {
    MonitoringHost(section: .overview) { _ in OverviewRoot() }
  }
}
