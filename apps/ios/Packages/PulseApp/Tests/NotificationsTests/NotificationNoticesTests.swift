import AppShell
import Foundation
import Synchronization
import Testing
@testable import Notifications

@Suite("Notification notice content")
@MainActor
struct NotificationNoticesTests {
  @Test func removedNoticeShape() {
    let calls = Mutex(0)
    let notice = NotificationNotices.removed(
      RemovedNotice(nickname: "Home lab", at: Date(timeIntervalSince1970: 1_800_000_000)),
      onDismiss: { calls.withLock { $0 += 1 } })
    #expect(notice.id == "notifications.removed")
    #expect(notice.id == NotificationNotices.removedID)
    #expect(notice.tone == .danger)
    #expect(!notice.autoDismiss)
    #expect(notice.title == NotificationsStrings.noticeRemovedTitle)
    #expect(notice.message == NotificationsStrings.noticeRemovedMessage(server: "Home lab"))
    #expect(String(localized: notice.message).contains("Home lab"))
    #expect(notice.onDismiss != nil)
    notice.onDismiss?()
    #expect(calls.withLock { $0 } == 1)
  }

  @Test func oldServerWarningShape() {
    let id = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!
    let warning = PushWarning(id: id, kind: .oldServerMaySend(nickname: "Staging"),
                              at: Date(timeIntervalSince1970: 1_800_000_000))
    let notice = NotificationNotices.oldServerMaySend(warning)
    #expect(notice.id == "notifications.warning.00000000-0000-0000-0000-000000000001")
    #expect(notice.id == NotificationNotices.warningID(id))
    #expect(notice.tone == .warn)
    #expect(!notice.autoDismiss)
    #expect(notice.onDismiss == nil)
    #expect(notice.title == NotificationsStrings.warningOldServerTitle(server: "Staging"))
    #expect(notice.message == NotificationsStrings.warningOldServerMessage(server: "Staging"))
    #expect(String(localized: notice.title).contains("Staging"))
    #expect(String(localized: notice.message).contains("Staging"))
  }
}
