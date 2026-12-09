import AppShell
import ConnectionStore
import SwiftUI

/// Marks the push server's row in Settings › Servers. An identity marker, not a status: `.info` dot, bell and
/// "Notifications".
struct PushServerMarker: View {
  var body: some View {
    StatusLabel(StatusPresentation(tone: .info, label: NotificationsStrings.markerLabel, symbol: "bell",
                                   variant: .dot))
      .accessibilityLabel(Text(NotificationsStrings.markerA11y))
  }

  /// The Settings server-row accessory closure. `nil` for every server but the push server, so a server list without
  /// push looks exactly as it does today. Shown while a pairing exists, including while suspended.
  @MainActor
  static func accessory(for coordinator: NotificationsCoordinator) -> @MainActor @Sendable (ServerID) -> AnyView? {
    { [weak coordinator] id in
      guard let coordinator, coordinator.pushServerID == id else { return nil }
      // No identifier here: the Settings row wraps the accessory in `settings.server.accessory.<id>`.
      return AnyView(PushServerMarker())
    }
  }
}
