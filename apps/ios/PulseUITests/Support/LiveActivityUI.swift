import XCTest
import PulseKit
import PulseMock

/// Shared steps for the suites that follow an alert and read its Live Activity from Springboard's cover sheet. The
/// banner's text rows are one element carrying the combined VoiceOver label, and each button is its own element.
@MainActor
enum LiveActivityUI {
  // MARK: Launch and follow

  /// Launches with the first of `mocks` paired as the push server (writes and Live Activities available), every mock
  /// serving `alerts` when given, and `-PulseDebugWrites` set to `debugWrites`. Starts from a cover
  /// sheet with no Pulse activity.
  static func launch(_ test: XCTestCase, mocks: Int = 1, alerts: Data? = nil,
                     debugWrites: [String] = ["available"]) async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(
      test, count: mocks, configuration: .init(controlRoutes: true, pushCapability: true, writes: .available))
    if let alerts { try await harness.overrideBody(alerts, for: .alerts) }
    NotificationsScreens.clearPushState(after: test, using: harness)
    // An ended activity stays on the cover sheet for 15 minutes, across tests and launches. This block runs before the
    // one above, while the app is still running: the system starts a terminated app in the background to tell it that
    // its activity ended, and the next test's launch would then attach to that process, without its launch arguments.
    test.addTeardownBlock { @MainActor in
      clearActivities()
      NotificationsUI.closeNotificationCenter()
    }
    // The launch ends activities an earlier run left active; the ended ones are then cleared.
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = debugWrites
    }
    clearActivities()
    XCTAssertFalse(activities.firstMatch.exists, "the cover sheet still lists an earlier activity")
    NotificationsUI.closeNotificationCenter()
    app.activate()
    return (harness, app)
  }

  /// Opens the alert's detail on the active server and follows it.
  static func follow(_ fingerprint: String, in app: XCUIApplication) throws {
    try tapFollow(fingerprint, in: app)
    MonitoringUI.expect(app, "glance.following", timeout: 15)
  }

  /// Opens the alert's detail on the active server and taps Follow.
  static func tapFollow(_ fingerprint: String, in app: XCUIApplication) throws {
    let name = try XCTUnwrap(alertNames()[fingerprint])
    // Delivered to the running app: `XCUIApplication.open(_:)` would relaunch it.
    try MonitoringUI.deliver(app, "alert?fp=\(fingerprint)")
    // An earlier alert's detail may still be showing, so wait for this one's name.
    let title = app.descendants(matching: .any).matching(identifier: Identifiers.alertDetailName)
      .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 10), "detail does not show \(name)")
    MonitoringUI.reveal(app, "glance.follow").tap()
  }

  /// The typical alerts' names by fingerprint.
  static func alertNames() throws -> [String: String] {
    let alerts = try MonitoringUI.fixture(.alerts)["alerts"] as? [[String: Any]] ?? []
    return Dictionary(uniqueKeysWithValues: alerts.compactMap { alert in
      guard let fingerprint = alert["fingerprint"] as? String, let name = alert["name"] as? String else { return nil }
      return (fingerprint, name)
    })
  }

  // MARK: Cover sheet

  /// Sends the app to the background and opens the cover sheet.
  static func showCoverSheet() {
    XCUIDevice.shared.press(.home)
    NotificationsUI.openNotificationCenter()
  }

  /// The Live Activity banners on the cover sheet. Pulse is the only app on the test simulator that starts any.
  static var activities: XCUIElementQuery {
    NotificationsUI.springboard.descendants(matching: .any).matching(identifier: "activity-content-view")
  }

  /// The text rows of an activity whose combined label contains every one of `texts`.
  static func activity(_ texts: [String]) -> XCUIElement {
    let labels = texts.map { NSPredicate(format: "label CONTAINS %@", $0) }
    return activities.descendants(matching: .any)
      .matching(NSCompoundPredicate(andPredicateWithSubpredicates: labels)).firstMatch
  }

  /// The activity's button whose label starts with `prefix` ("Acknowledge {name}", "Unfollow {name}").
  static func activityButton(_ prefix: String) -> XCUIElement {
    activities.descendants(matching: .button).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
  }

  /// Waits for an activity reading every one of `texts` on the open cover sheet. Right after an install Springboard can
  /// open the cover sheet with a blank cell in the activity's place and leave it blank, so it is reopened twice.
  static func expectActivity(_ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
    for attempt in 0..<3 {
      if attempt > 0 {
        NotificationsUI.closeNotificationCenter()
        NotificationsUI.openNotificationCenter()
      }
      if activity(texts).waitForExistence(timeout: 10) { return }
    }
    let labels = activities.descendants(matching: .any).allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
    XCTFail("no Live Activity reads \(texts); the cover sheet's activities read \(labels)", file: file, line: line)
  }

  /// Opens the cover sheet and removes every activity on it with its "Clear" swipe action.
  static func clearActivities() {
    NotificationsUI.openNotificationCenter()
    for _ in 0..<5 {
      let banner = activities.firstMatch
      guard banner.waitForExistence(timeout: 1) else { return }
      banner.swipeLeft()
      let clear = NotificationsUI.springboard.buttons
        .matching(NSPredicate(format: "label BEGINSWITH[c] 'Clear'")).firstMatch
      if clear.waitForExistence(timeout: 3) { clear.tap() }
      _ = banner.waitForNonExistence(timeout: 3)
    }
  }
}
