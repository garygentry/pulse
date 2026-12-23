import AppShell
import ConnectionStore
import SwiftUI

/// Wraps a section root. Asks the coordinator to follow the active server and gives the content the current session.
///
/// The content gets a new subtree per server, so no view state from the previous server survives a switch. The
/// session itself is owned by the coordinator, not by this view's task.
///
/// The host also registers the section's Monitoring destinations, outside the session check. A route can switch server
/// and push a detail in one frame; if the registration went away with the previous server's content, SwiftUI would
/// resolve the push without it and could leave the detail blank.
struct MonitoringHost<Content: View>: View {
  @Environment(ConnectionStore.self) private var store
  @Environment(MonitoringCoordinator.self) private var coordinator
  let section: AppSection
  @ViewBuilder let content: (MonitoringSession) -> Content

  init(section: AppSection, @ViewBuilder content: @escaping (MonitoringSession) -> Content) {
    self.section = section
    self.content = content
  }

  var body: some View {
    Group {
      if let session = coordinator.session, session.server.id == store.active?.id {
        content(session).id(session.server.id)
      } else {
        StateView.loading
      }
    }
    .monitoringDestinations()
    .task(id: store.active?.id) {
      await coordinator.activeServerChanged()
      coordinator.session?.visibleSection = section
    }
    .onAppear { coordinator.session?.visibleSection = section }
    .onDisappear {
      if coordinator.session?.visibleSection == section { coordinator.session?.visibleSection = nil }
    }
  }
}
