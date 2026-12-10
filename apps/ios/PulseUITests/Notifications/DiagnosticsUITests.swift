import XCTest
import PulseKit
import PulseMock

/// The Diagnostics contribution (REQ-OBS-01, REQ-OBS-03): with push on, the Notifications group
/// (`diagnostics.notifications`) comes after the built-in read-failures group.
final class DiagnosticsUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Seeded on, Settings › Diagnostics: the read-failures header, then the Notifications header, in scroll order.
  @MainActor
  func testNotificationsGroupOrder() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    // The group shows once the pairing is located; wait for the Settings status first.
    try NotificationsScreens.settingsNotifications(app)
    NotificationsScreens.expectStatus(app, "on")

    let row = app.element(Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row")
    row.tap()
    XCTAssertTrue(app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 5), "Diagnostics is not shown")

    NotificationsScreens.assertScrollOrder(app, [
      (Identifiers.diagnosticsReadFailures, app.element(Identifiers.diagnosticsReadFailures)),
      (Identifiers.diagnosticsNotifications, app.element(Identifiers.diagnosticsNotifications)),
    ])
    XCTAssertTrue(MonitoringUI.reveal(app, Identifiers.diagnosticsNotifications("state")).exists,
                  "the Notifications group has no registration state row")
  }
}
