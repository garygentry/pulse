#if DEBUG
import Foundation
import Testing
import PulseKit
import UserNotifications
@testable import DebugSupport

@Suite struct DebugInjectorContentTests {
  private func spec(_ scenario: String) throws -> DebugNotificationSpec {
    let fixtures = try #require(DebugPushFixtures(environment: ContractDirectory.environment()))
    return try fixtures.notification(for: scenario)
  }

  @Test("firing-critical: Time Sensitive, badge 3, firing category, pulse in userInfo, default sound")
  func firingCritical() throws {
    let spec = try spec("firing-critical")
    let content = DebugNotificationContent.make(from: spec)
    #expect(content.interruptionLevel == .timeSensitive)
    #expect(content.badge == 3)
    #expect(content.categoryIdentifier == "PULSE_ALERT_FIRING")
    #expect(content.userInfo["pulse"] != nil)
    #expect(content.userInfo["aps"] != nil)
    #expect(content.title == spec.title)
    #expect(content.body == spec.body)
    #expect(content.sound != nil)
  }

  @Test("no-badge leaves the badge nil")
  func noBadge() throws {
    #expect(DebugNotificationContent.make(from: try spec("no-badge")).badge == nil)
  }

  @Test("Each interruption level maps one to one; no sound when the spec plays none")
  func levels() {
    for (level, expected) in [(PushInterruptionLevel.passive, UNNotificationInterruptionLevel.passive),
                              (.active, .active), (.timeSensitive, .timeSensitive)] {
      let spec = DebugNotificationSpec(identifier: "x", title: "t", body: "b", categoryIdentifier: "",
                                       interruptionLevel: level, playsSound: false, badge: nil,
                                       userInfoJSON: Data("{}".utf8))
      let content = DebugNotificationContent.make(from: spec)
      #expect(content.interruptionLevel == expected)
      #expect(content.sound == nil)
      #expect(content.badge == nil)
    }
  }
}
#endif
