import XCTest
import PulseKit
import PulseMock

/// Pins the Springboard element shapes the notification suites rely on, through `NotificationsUI` only: the banner
/// of a foreground notification, its Notification Center cell, the Home Screen icon badge, and clearing.
final class NotificationsUISmokeTests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
    // Notification Center persists across tests and launches.
    await MainActor.run { NotificationsUI.clearDelivered(XCUIApplication()) }
  }

  /// `firing-critical` injected through the debug notify link shows a banner, one Notification Center cell and icon
  /// badge 3 (its `aps.badge`); `clearDelivered` then removes the cell.
  @MainActor
  func testSpringboardShapes() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    // The app corrects the icon badge from the push server's alerts when they are current (typical: 2 firing), which
    // can land before the icon is read; stale alerts leave the badge to the payload.
    try await harness.select(scenario: "all-optional", for: .alerts)
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    let title = NotificationsUI.firingCriticalTitle

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 5)
    let banner = NotificationsUI.banner(titled: title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for \(title)")
    XCTAssertTrue(banner.label.contains("Firing on host-001.example.net"), "banner label \(banner.label)")
    XCTAssertTrue(banner.waitForNonExistence(timeout: 20), "the banner did not go away")

    XCTAssertEqual(NotificationsUI.notificationCount(titled: title), 1)
    let cell = NotificationsUI.notificationCenterCell(titled: title)
    XCTAssertTrue(cell.waitForExistence(timeout: 5), "no Notification Center cell for \(title)")
    NotificationsUI.closeNotificationCenter()

    XCTAssertEqual(NotificationsUI.iconBadge(), 3, "the icon badge is not the payload's badge")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

    NotificationsUI.clearDelivered(app)
    XCTAssertEqual(NotificationsUI.notificationCount(titled: title), 0, "clearDelivered left the notification")
  }
}
