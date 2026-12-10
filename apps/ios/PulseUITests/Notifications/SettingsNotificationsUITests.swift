import XCTest
import PulseKit
import PulseMock

/// The Settings contributions: the Notifications section sits between the Servers section and the Diagnostics row
/// when a server has push, is absent when no server advertises push (REQ-COMPAT-02), and the push server marker
/// (`settings.server.accessory.<id>`) appears on the push server's row only (REQ-STAT-03).
final class SettingsNotificationsUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Seeded on: Servers (its last row, "Add server"), then the Notifications header, then the Diagnostics row, in
  /// scroll order.
  @MainActor
  func testContributionPlacement() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await launch(harness, seed: "on")
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")
    let serverRow = app.serverRows(port: harness.primary.baseURL.mockPort).firstMatch
    XCTAssertTrue(serverRow.waitForExistence(timeout: 10), "no row for the server")

    NotificationsScreens.assertScrollOrder(app, [
      ("server row", serverRow),
      (Identifiers.settingsServersAdd, app.element(Identifiers.settingsServersAdd)),
      (Identifiers.notificationsHeader, app.element(Identifiers.notificationsHeader)),
      (Identifiers.settingsDiagnosticsRow, app.element(Identifiers.settingsDiagnosticsRow)),
    ])
  }

  /// A mock without the push capability: Settings shows no Notifications section anywhere.
  @MainActor
  func testAbsentWithoutPush() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")
    let diagnostics = app.element(Identifiers.settingsDiagnosticsRow)
    // Walk the whole list down to the Diagnostics row (and past it) looking for the section.
    for _ in 0..<8 {
      XCTAssertFalse(app.element(Identifiers.notificationsHeader).exists, "a Notifications section is shown")
      if diagnostics.exists && diagnostics.isHittable { break }
      app.swipeUp()
    }
    XCTAssertTrue(diagnostics.exists && diagnostics.isHittable, "Settings has no Diagnostics row")
    app.swipeUp()
    XCTAssertFalse(app.element(Identifiers.notificationsHeader).exists, "a Notifications section is shown")
  }

  /// Two servers, push on the first (the seed pairs the first saved server; the second stays active): exactly one
  /// marker exists, and it sits on the push server's row, not on the other one.
  @MainActor
  func testServerAccessory() async throws {
    let harness = try await MockHarness.start(self, count: 2, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await launch(harness, seed: "on")
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")

    let pushRow = app.serverRows(port: harness.mocks[0].baseURL.mockPort).firstMatch
    let otherRow = app.serverRows(port: harness.mocks[1].baseURL.mockPort).firstMatch
    XCTAssertTrue(pushRow.waitForExistence(timeout: 10), "no row for the push server")
    XCTAssertTrue(otherRow.waitForExistence(timeout: 10), "no row for the other server")

    let accessories = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@", Identifiers.settingsServerAccessoryPrefix))
    let accessory = accessories.firstMatch
    XCTAssertTrue(accessory.waitForExistence(timeout: 15), "no push server marker in Settings")
    XCTAssertEqual(accessories.count, 1, "expected exactly one push server marker")

    // The marker is the row's sibling directly below it: below the push server's row, and with no other row between.
    let marker = accessory.frame
    let push = pushRow.frame
    let other = otherRow.frame
    XCTAssertGreaterThanOrEqual(marker.minY, push.maxY - 1, "the marker is not below the push server's row")
    XCTAssertFalse(other.minY > push.minY && other.minY < marker.minY,
                   "the marker sits under the other server's row: push \(push), other \(other), marker \(marker)")
    XCTAssertLessThan(marker.minY - push.maxY, push.height, "the marker is not next to the push server's row")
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
