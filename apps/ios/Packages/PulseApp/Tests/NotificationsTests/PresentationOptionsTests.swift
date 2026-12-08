import Foundation
import NotificationsCore
import PulseMock
import Testing
import UserNotifications
@testable import Notifications

@Suite("Presentation options")
struct PresentationOptionsTests {
  @Test("Banner, list and badge always; sound only when asked")
  func options() {
    #expect(NotificationDelegate.presentationOptions(hasSound: false) == [.banner, .list, .badge])
    #expect(NotificationDelegate.presentationOptions(hasSound: true) == [.banner, .list, .badge, .sound])
  }

  @Test("hasSound: a content sound, aps.sound alone, or neither")
  func hasSound() {
    #expect(NotificationDelegate.hasSound(true, userInfo: [:]))
    #expect(NotificationDelegate.hasSound(false, userInfo: ["aps": ["sound": "default"]]))
    #expect(!NotificationDelegate.hasSound(false, userInfo: ["aps": ["badge": 1]]))
    #expect(!NotificationDelegate.hasSound(false, userInfo: ["aps": "nonsense"]))
    #expect(!NotificationDelegate.hasSound(false, userInfo: [:]))
  }

  @Test("Every push-payload fixture gives options matching its aps.sound")
  func everyFixture() throws {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries().filter { $0.group == "push-payload" }
    #expect(!entries.isEmpty)
    for entry in entries {
      let object = try JSONSerialization.jsonObject(with: try catalog.data(for: entry))
      let json = try #require(object as? [String: Any], "\(entry.scenario)")
      let userInfo = Dictionary(uniqueKeysWithValues: json.map { (AnyHashable($0.key), $0.value) })
      let aps = json["aps"] as? [String: Any]
      let expected: UNNotificationPresentationOptions = aps?["sound"] != nil
        ? [.banner, .list, .badge, .sound] : [.banner, .list, .badge]
      let options = NotificationDelegate.presentationOptions(
        hasSound: NotificationDelegate.hasSound(false, userInfo: userInfo))
      #expect(options == expected, "\(entry.scenario)")
    }
  }
}
