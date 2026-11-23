import AppShell
import SwiftUI

/// Reads the coordinator's session and renders `content` for it, or `StateView.loading` while there is none (the
/// window between an active-server change and the new session, or no active server).
struct SessionReader<Content: View>: View {
  @Environment(MonitoringCoordinator.self) private var coordinator
  @ViewBuilder let content: (MonitoringSession) -> Content

  var body: some View {
    if let session = coordinator.session {
      // A new server gives a new identity, so every @State below (sheets, expansion, announcer baseline) starts clean.
      content(session).id(session.server.id)
    } else {
      StateView.loading
    }
  }
}
