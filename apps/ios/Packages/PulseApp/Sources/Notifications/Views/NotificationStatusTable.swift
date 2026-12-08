import AppShell
import Foundation
import NotificationsCore

/// Tone, symbol, text and variant for every `NotificationStatus`. App-only: there is no web counterpart, so it lives
/// here rather than in AppShell's `StatusTables`.
///
/// Tone rule: `.danger` or `.warn` exactly when `status.isProblem`. Every row is `.soft` except `off` (`.outline`).
enum NotificationStatusTable {
  /// The presentation for `status`. `serverName` only affects `on`.
  static func presentation(_ status: NotificationStatus, serverName: String?) -> StatusPresentation {
    switch status {
    case .removedByServer:
      StatusPresentation(tone: .danger, label: NotificationsStrings.statusRemoved, symbol: "xmark.octagon")
    case .needsPermission:
      StatusPresentation(tone: .warn, label: NotificationsStrings.statusNeedsPermission, symbol: "bell.slash")
    case .unavailableOnServer:
      StatusPresentation(tone: .warn, label: NotificationsStrings.statusUnavailable,
                         symbol: "exclamationmark.triangle")
    case .registrationFailed:
      StatusPresentation(tone: .danger, label: NotificationsStrings.statusRegistrationFailed,
                         symbol: "exclamationmark.octagon")
    case .refreshOverdue:
      StatusPresentation(tone: .warn, label: NotificationsStrings.statusRefreshOverdue,
                         symbol: "clock.badge.exclamationmark")
    case .preferencesPendingSync:
      StatusPresentation(tone: .pending, label: NotificationsStrings.statusPendingSync,
                         symbol: "arrow.triangle.2.circlepath")
    case .settingUp:
      StatusPresentation(tone: .pending, label: NotificationsStrings.statusSettingUp, symbol: "hourglass")
    case .on:
      StatusPresentation(tone: .ok, label: onLabel(serverName), symbol: "checkmark.circle")
    case .off:
      StatusPresentation(tone: .neutral, label: NotificationsStrings.statusOff, symbol: "minus.circle",
                         variant: .outline)
    }
  }

  /// "On for <server>", or plain "On" when the name is nil, empty or only whitespace.
  static func onLabel(_ serverName: String?) -> LocalizedStringResource {
    let trimmed = serverName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return trimmed.isEmpty ? NotificationsStrings.statusOnUnnamed : NotificationsStrings.statusOn(server: trimmed)
  }
}
