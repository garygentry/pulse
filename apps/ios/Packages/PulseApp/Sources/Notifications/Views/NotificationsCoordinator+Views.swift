import AppShell
import ConnectionStore
import PulseKit
import SwiftUI

extension NotificationsCoordinator {
  /// The Settings › Notifications section, placed between the server list and the Diagnostics group.
  public var settingsContribution: SettingsContribution {
    SettingsContribution(id: "notifications", order: 100) { AnyView(NotificationsSettingsSection(coordinator: self)) }
  }

  /// The Diagnostics › Notifications section, rendered after the built-in sections.
  public var diagnosticsContribution: DiagnosticsContribution {
    DiagnosticsContribution(id: "notifications", order: 100) {
      AnyView(NotificationDiagnosticsSection(coordinator: self))
    }
  }

  /// The push-server marker for a Settings server row, or `nil` for any other server and while push is off.
  public func pushServerMarker(for server: ServerID) -> AnyView? { PushServerMarker.accessory(for: self)(server) }
}
