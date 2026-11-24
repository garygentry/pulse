import XCTest
import PulseKit
import PulseMock

/// The Alerts tab badge: it equals the Overview "Firing alerts (N)" count, and is hidden at zero and before the
/// first data. The badge is read from the Alerts tab-bar button's accessibility value.
final class BadgeUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// The badge shows the same number as the Overview firing strip's heading.
  @MainActor
  func testBadgeEqualsOverviewCount() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    let heading = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Firing alerts (")).firstMatch
    XCTAssertTrue(heading.waitForExistence(timeout: 10), "no 'Firing alerts (N)' heading on the Overview")
    let count = try XCTUnwrap(Int(heading.label.drop { !$0.isNumber }.prefix { $0.isNumber }),
                              "heading '\(heading.label)' has no count")
    let fixtureCount = (try MonitoringUI.fixture(.overview)["alerts"] as? [Any])?.count
    XCTAssertEqual(count, fixtureCount, "the heading does not count the overview's alerts")
    XCTAssertGreaterThan(count, 0)
    try await MonitoringUI.expectAlertsBadge(app, count)

    // The badge is the Overview count, not the Alerts list's row count, and follows a live change.
    try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
      body["alerts"] = Array((body["alerts"] as? [Any] ?? []).prefix(1))
    }, for: .overview)
    _ = try await harness.primary.emitTick(changing: [.overview])
    try await expectAttribute(heading, NSPredicate(format: "label == %@", "Firing alerts (1)"), timeout: 10,
                              description: "read 'Firing alerts (1)'")
    try await MonitoringUI.expectAlertsBadge(app, 1)
  }

  /// `empty`: no firing alerts, no badge.
  @MainActor
  func testHiddenWhenEmpty() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.select(scenario: "empty", for: .overview)
    let app = try await MonitoringUI.launchLive(harness)
    MonitoringUI.expect(app, Identifiers.overviewLastUpdated, timeout: 15)
    try await MonitoringUI.expectAlertsBadge(app, nil)
  }

  /// An unreachable server before any data has arrived: no badge.
  @MainActor
  func testHiddenWithNoData() async throws {
    let harness = try await MockHarness.start(self, condition: .unreachable)
    let app = AppLauncher.launch(LaunchConfiguration(mockServers: harness.mocks.map(\.baseURL)))
    _ = MonitoringUI.expectBanner(app, tone: StateText.Tone.danger, timeout: 45)
    XCTAssertFalse(app.element(Identifiers.overviewLastUpdated).exists, "overview data arrived from an unreachable mock")
    try await MonitoringUI.expectAlertsBadge(app, nil)
  }
}
