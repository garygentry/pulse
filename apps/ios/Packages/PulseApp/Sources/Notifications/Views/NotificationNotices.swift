import AppShell
import Foundation

/// The content of the two in-app notices this feature posts through `NoticeCenter`.
enum NotificationNotices {
  /// One id, so a repost replaces rather than stacks.
  static let removedID = "notifications.removed"

  /// The server removed this iPhone. Shown once; dismissing it acknowledges it, which clears the removed-by-server
  /// status.
  static func removed(_ notice: RemovedNotice,
                      onDismiss: @escaping @MainActor @Sendable () -> Void) -> Notice {
    Notice(id: removedID, tone: .danger,
           title: NotificationsStrings.noticeRemovedTitle,
           message: NotificationsStrings.noticeRemovedMessage(server: notice.nickname),
           autoDismiss: false, onDismiss: onDismiss)
  }

  /// The banner id of a persisted warning.
  static func warningID(_ id: UUID) -> String { "notifications.warning.\(id.uuidString)" }

  /// The old-server warning, with the same words as the Settings row. `onDismiss` is `nil`: dismissing the banner
  /// leaves the persisted warning readable in Settings until dismissed there.
  static func oldServerMaySend(_ warning: PushWarning) -> Notice {
    switch warning.kind {
    case .oldServerMaySend(let nickname):
      Notice(id: warningID(warning.id), tone: .warn,
             title: NotificationsStrings.warningOldServerTitle(server: nickname),
             message: NotificationsStrings.warningOldServerMessage(server: nickname),
             autoDismiss: false, onDismiss: nil)
    }
  }
}
