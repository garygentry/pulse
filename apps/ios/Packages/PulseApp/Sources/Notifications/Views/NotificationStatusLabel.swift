import AppShell
import NotificationsCore
import SwiftUI

/// A notification status as symbol + text, from `NotificationStatusTable`.
/// Identifier: `notifications.status.<identifierKey>`.
struct NotificationStatusLabel: View {
  let status: NotificationStatus
  let serverName: String?

  var body: some View {
    StatusLabel(NotificationStatusTable.presentation(status, serverName: serverName))
      .accessibilityIdentifier("notifications.status.\(status.identifierKey)")
  }
}

extension NotificationStatus {
  /// A stable token per case, for accessibility identifiers, screenshot names and the Debug status seed.
  /// Never shown to the operator.
  var identifierKey: String {
    switch self {
    case .removedByServer: "removedByServer"
    case .needsPermission: "needsPermission"
    case .unavailableOnServer: "unavailableOnServer"
    case .registrationFailed: "registrationFailed"
    case .refreshOverdue: "refreshOverdue"
    case .preferencesPendingSync: "preferencesPendingSync"
    case .settingUp: "settingUp"
    case .on: "on"
    case .off: "off"
    }
  }
}
