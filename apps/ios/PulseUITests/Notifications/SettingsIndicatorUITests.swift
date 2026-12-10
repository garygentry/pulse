import XCTest
import PulseKit
import PulseMock

/// The Settings tab indicator (REQ-STAT-02): a notification problem puts the attention phrase in the `tab.settings`
/// button's accessibility value; a healthy status leaves the value empty. The phrase is the English value of
/// `notifications.indicator.attention` in the Notifications String Catalog.
final class SettingsIndicatorUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Seeded `registrationFailed`, the launch retry failing with a server error: the value carries the phrase.
  @MainActor
  func testAttentionPhraseOnProblem() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    try await harness.select(scenario: "server-error", for: .deviceRegister)
    let app = try await launch(harness, seed: "registrationFailed")

    let tab = try app.sectionTab("settings")
    MonitoringUI.expectMatch(tab, NSPredicate(format: "value CONTAINS %@", NotificationsScreens.attentionPhrase),
                             timeout: 15)
    // The value follows the Notifications status, which Settings shows as the problem.
    try NotificationsScreens.settingsNotifications(app)
    NotificationsScreens.expectStatus(app, "registrationFailed")
    XCTAssertTrue((tab.value as? String ?? "").contains(NotificationsScreens.attentionPhrase),
                  "the Settings tab lost the attention phrase: \(String(describing: tab.value))")
  }

  /// Seeded on: once Settings shows On, the Settings tab's value is empty.
  @MainActor
  func testEmptyWhenHealthy() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await launch(harness, seed: "on")

    try NotificationsScreens.settingsNotifications(app)
    NotificationsScreens.expectStatus(app, "on")
    let tab = try app.sectionTab("settings")
    let value = tab.value as? String ?? ""
    XCTAssertEqual(value, "", "the healthy Settings tab has a value: \(value)")
  }

  @MainActor
  private func launch(_ harness: MockHarness, seed: String) async throws -> XCUIApplication {
    try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = seed
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
  }
}
