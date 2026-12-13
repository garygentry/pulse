import XCTest
import PulseKit
import PulseMock

/// Delivery and presentation of notifications: collapse by request identifier, the payload's badge, the
/// foreground banner, a burst of notifications, an unknown category and an undecodable payload.
///
/// Every case starts a push-capable mock and launches seeded on with the stub APNs token and granted permission.
/// Notifications are posted by the Debug injector (`pulse://debug/notify` or `-PulseDebugInjectNotification`), which
/// uses the real system authorization, so Springboard's prompt is answered once after launch.
final class NotificationDeliveryUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
    // Notification Center and the icon badge persist across tests and launches.
    await MainActor.run { NotificationsUI.clearDelivered(XCUIApplication()) }
  }

  // MARK: Collapse by request identifier

  /// `firing-critical` then `resolved` for the same alert leave exactly one Notification Center cell: both carry the
  /// collapse id, which the injector uses as the request identifier, so the second replaces the first. Category and
  /// the requested interruption level are content-side checks (DebugInjectorContentTests); this case checks
  /// presentation and collapse only, and never reads a Springboard Time Sensitive label.
  @MainActor
  func testCategoryAndCollapse() async throws {
    let (_, app) = try await launchSeeded()
    let title = try fixtureTitle("firing-critical")

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical")
    XCTAssertTrue(banner.waitForNonExistence(timeout: 20), "the firing banner did not go away")

    XCTAssertEqual(try fixtureTitle("resolved"), title, "firing and resolved no longer share a title")
    // `resolved` asks for the passive level, so iOS delivers it to Notification Center without a banner.
    try NotificationsUI.deliverDebugNotify(app, scenario: "resolved")

    NotificationsUI.openNotificationCenter()
    let resolvedCell = NotificationsUI.notificationCells(titled: title)
      .matching(NSPredicate(format: "label CONTAINS %@", "Resolved on")).firstMatch
    XCTAssertTrue(resolvedCell.exists, "the resolved notification was not delivered")
    XCTAssertEqual(NotificationsUI.notificationCount(titled: title), 1,
                   "firing then resolved did not collapse into one cell")
  }

  // MARK: Payload badge

  /// The icon badge follows the payload's `aps.badge` (3); a payload without a badge leaves it unchanged.
  @MainActor
  func testBadgeSetFromPayload() async throws {
    // The app corrects the badge from the push server's alerts only when they are current; stale alerts leave the
    // icon badge to the payloads alone.
    let (_, app) = try await launchSeeded { _ in } prepare: { harness in
      try await harness.select(scenario: "all-optional", for: .alerts)
    }

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    XCTAssertTrue(NotificationsUI.banner(titled: try fixtureTitle("firing-critical")).waitForExistence(timeout: 10),
                  "no banner for firing-critical")
    XCTAssertEqual(NotificationsUI.iconBadge(), 3, "the icon badge is not firing-critical's badge")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

    try NotificationsUI.deliverDebugNotify(app, scenario: "no-badge")
    XCTAssertTrue(NotificationsUI.banner(titled: try fixtureTitle("no-badge")).waitForExistence(timeout: 10),
                  "no banner for no-badge")
    XCTAssertEqual(NotificationsUI.iconBadge(), 3, "a payload without a badge changed the icon badge")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
  }

  // MARK: Foreground banner

  /// A notification delivered while the app is in the foreground is shown as a banner.
  @MainActor
  func testForegroundBanner() async throws {
    let (_, app) = try await launchSeeded()
    XCTAssertEqual(app.state, .runningForeground)

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    XCTAssertTrue(NotificationsUI.banner(titled: NotificationsUI.firingCriticalTitle).waitForExistence(timeout: 10),
                  "no foreground banner for \(NotificationsUI.firingCriticalTitle)")
    XCTAssertEqual(app.state, .runningForeground, "the banner took the app out of the foreground")
  }

  // MARK: Separate cells per notification

  /// Four notifications injected at launch each get their own Notification Center cell, found by the fixture's
  /// `aps.alert.title`.
  @MainActor
  func testBurst() async throws {
    let scenarios = ["summary-mixed", "firing-critical", "firing-warning", "firing-info"]
    let (_, app) = try await launchSeeded { config in config.injectNotifications = scenarios }
    NotificationsUI.allowIfPrompted(timeout: 3)
    let titles = try scenarios.map { try fixtureTitle($0) }
    XCTAssertEqual(Set(titles).count, scenarios.count, "the burst fixtures do not have distinct titles")

    // Let the banners go before opening Notification Center.
    for title in titles {
      XCTAssertTrue(NotificationsUI.banner(titled: title).waitForNonExistence(timeout: 20),
                    "the banner for \(title) did not go away")
    }
    NotificationsUI.openNotificationCenter()
    expandPulseStack()
    for (scenario, title) in zip(scenarios, titles) {
      let cell = burstCell(title)
      if !cell.waitForExistence(timeout: 5) { NotificationsUI.reveal(cell) }
      let listed = NotificationsUI.pulseCells.allElementsBoundByIndex.map(\.label)
      XCTAssertTrue(cell.exists, "no Notification Center cell for \(scenario) (\(title)); listed: \(listed)")
    }
    NotificationsUI.closeNotificationCenter()
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
  }

  // MARK: Unknown category

  /// A payload whose category this app version does not know is still presented, and tapping it routes by its
  /// target (alert `0000000000000001`), not by its category.
  @MainActor
  func testUnknownCategory() async throws {
    let (_, app) = try await launchSeeded()
    try app.sectionTab("settings").tap()

    try NotificationsUI.deliverDebugNotify(app, scenario: "unknown-enum-push-category")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: try fixtureTitle("unknown-enum-push-category"))
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "the unknown-category notification was not presented")
    banner.tap()

    // The mock's `typical` alerts name the targeted alert `HostDown`.
    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: "HostDown"),
                 in: app, timeout: 15)
  }

  // MARK: Undecodable payload

  /// An undecodable payload (`pulse` removed, `aps.alert` kept) is still presented by iOS; tapping it opens the
  /// Overview root and never alert detail.
  @MainActor
  func testMalformedPayloadOpensOverview() async throws {
    let (_, app) = try await launchSeeded()
    // Start away from Overview, so landing there is the tap's doing.
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForNonExistence(timeout: 5))

    try NotificationsUI.deliverDebugNotify(app, scenario: "debug-undecodable")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: NotificationsUI.firingCriticalTitle)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "the undecodable notification was not presented")
    banner.tap()

    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 15),
                  "the undecodable notification did not open Overview")
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).waitForExistence(timeout: 3),
                   "the undecodable notification opened alert detail")
  }

  // MARK: Helpers

  /// Starts a push-capable mock and launches seeded on with the stub token and granted permission.
  @MainActor
  private func launchSeeded(file: StaticString = #filePath, line: UInt = #line,
                            _ configure: (inout LaunchConfiguration) -> Void = { _ in },
                            prepare: (MockHarness) async throws -> Void = { _ in })
    async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    try await prepare(harness)
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      configure(&config)
    }, file: file, line: line)
    return (harness, app)
  }

  /// The `aps.alert.title` of the push-payload fixture `scenario`.
  private func fixtureTitle(_ scenario: String, file: StaticString = #filePath, line: UInt = #line) throws -> String {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: "push-payload", kind: .payload, scenario: scenario)
    let object = try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any]
    let aps = try XCTUnwrap(object?["aps"] as? [String: Any], "\(scenario) has no aps", file: file, line: line)
    let alert = try XCTUnwrap(aps["alert"] as? [String: Any], "\(scenario) has no aps.alert", file: file, line: line)
    return try XCTUnwrap(alert["title"] as? String, "\(scenario) has no aps.alert.title", file: file, line: line)
  }

  /// The Notification Center cell whose title (the label part after "Pulse, <time>, ") is `title`. A summary's body
  /// may name an alert, so a plain `CONTAINS` would match it too.
  @MainActor
  private func burstCell(_ title: String) -> XCUIElement {
    NotificationsUI.notificationCells(titled: title)
      .matching(NSPredicate(format: "label CONTAINS %@", ", \(title), ")).firstMatch
  }

  /// Notification Center may group several Pulse notifications into one stack; tapping the stack expands it.
  @MainActor
  private func expandPulseStack() {
    let cells = NotificationsUI.pulseCells
    guard cells.firstMatch.waitForExistence(timeout: 5), cells.count == 1 else { return }
    let stack = cells.firstMatch
    NotificationsUI.reveal(stack)
    stack.tap()
    _ = cells.element(boundBy: 1).waitForExistence(timeout: 3)
  }
}
