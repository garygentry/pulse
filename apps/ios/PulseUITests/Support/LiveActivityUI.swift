import XCTest
import PulseKit
import PulseMock
import UIKit

/// Shared steps for the suites that follow an alert and read its Live Activity from Springboard's cover sheet. The
/// banner's text rows are one element carrying the combined VoiceOver label, and each button is its own element.
@MainActor
enum LiveActivityUI {
  /// The alert name in the `push-live-activity` fixtures.
  static let fixtureAlertName = "ExampleHostDown"

  // MARK: Launch and follow

  /// Launches with the first of `mocks` paired as the push server (writes and Live Activities available), every mock
  /// serving `alerts` when given, and `-PulseDebugWrites` set to `debugWrites`. Starts from a cover
  /// sheet with no Pulse activity.
  static func launch(_ test: XCTestCase, mocks: Int = 1, alerts: Data? = nil,
                     debugWrites: [String] = ["available"]) async throws -> (MockHarness, XCUIApplication) {
    let harness = try await start(test, mocks: mocks, alerts: alerts)
    let app = try await MonitoringUI.launchLive(harness) { config in
      configure(&config)
      config.debugWrites = debugWrites
    }
    clearEarlierActivities(app)
    return (harness, app)
  }

  /// The mocks `launch` starts, for a test that launches more than once.
  static func start(_ test: XCTestCase, mocks: Int = 1, alerts: Data? = nil) async throws -> MockHarness {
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
    return harness
  }

  /// Pairs the first mock as the push server, with writes available and notifications allowed.
  static func configure(_ config: inout LaunchConfiguration) {
    config.seedPushStatus = "on"
    config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
    config.stubNotificationPermission = "granted"
    config.debugWrites = ["available"]
  }

  /// Leaves the cover sheet without a Pulse activity and returns to `app`. The launch of `app` ended the activities an
  /// earlier run left active; the ended ones are cleared here.
  static func clearEarlierActivities(_ app: XCUIApplication) {
    clearActivities()
    XCTAssertFalse(activities.firstMatch.exists, "the cover sheet still lists an earlier activity")
    NotificationsUI.closeNotificationCenter()
    app.activate()
  }

  /// Opens the alert's detail on the active server and follows it.
  static func follow(_ fingerprint: String, in app: XCUIApplication) throws {
    try tapFollow(fingerprint, in: app)
    MonitoringUI.expect(app, "glance.following", timeout: 15)
  }

  /// Follows the alert until Springboard draws its activity, and leaves the app in front. Springboard sometimes never
  /// draws an activity that has just started (an empty cell and no Island, which only a new activity cures), so this
  /// follows again when that happens. `unfollow` taps detail's Unfollow.
  static func followVisibly(_ fingerprint: String, name: String, in app: XCUIApplication,
                            unfollow: () throws -> Void) throws {
    for attempt in 1...3 {
      try follow(fingerprint, in: app)
      showCoverSheet()
      let isShown = attempt == 3 || showsActivity([name])
      if attempt == 3 { expectActivity([name]) }
      NotificationsUI.closeNotificationCenter()
      app.activate()
      if isShown { return }
      try unfollow()
      MonitoringUI.expect(app, "glance.follow")
    }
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

  /// The typical alerts, every one of them firing: four, one more than a device can follow.
  static func allFiring() throws -> Data {
    try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        alert["state"] = "firing"
        alert["silencedBy"] = [String]()
        alert["inhibitedBy"] = [String]()
      }
    }
  }

  /// Applies the contract's Live Activity fixture with `event` and `status` to the running app's activity. Every
  /// fixture's stale date has passed, so the applied content is also stale unless `isCurrent`.
  static func apply(event: String, status: String, isCurrent: Bool = false, to app: XCUIApplication) throws {
    let scenario = try scenario(event: event, status: status)
    try NotificationsUI.deliverPairLink(app, "pulse://debug/live-activity?scenario=\(scenario)\(isCurrent ? "&current=1" : "")")
  }

  /// The name, in the contract index, of the plain `push-live-activity` payload with `event` and `status`: the one for
  /// the fixtures' usual alert, with no member unknown to this contract version.
  static func scenario(event: String, status: String) throws -> String {
    let catalog = try FixtureCatalog.locate()
    let match = try catalog.entries().first { entry in
      guard entry.operation == "push-live-activity",
            let body = try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any],
            Set(body.keys) == ["aps"], let aps = body["aps"] as? [String: Any],
            let state = aps["content-state"] as? [String: Any] else { return false }
      return aps["event"] as? String == event && state["status"] as? String == status
        && state["name"] as? String == fixtureAlertName
    }
    return try XCTUnwrap(match, "the contract has no \(event)/\(status) Live Activity payload").scenario
  }

  // MARK: Picker

  /// The picker's row for a followed alert. A dialog can expose its button more than once.
  static func pickerRow(_ app: XCUIApplication, _ fingerprint: String) -> XCUIElement {
    app.buttons.matching(identifier: "glance.follow.picker.\(fingerprint)").firstMatch
  }

  /// Cancels the open dialog, scrolling to its Cancel button at the large text sizes. (XCUITest never returns from a tap
  /// on an alert's button that is scrolled out of sight.)
  static func cancelPicker(_ app: XCUIApplication) throws {
    let dialog = app.alerts.firstMatch
    let cancel = dialog.buttons[try WriteCopy.english("detail.write.cancel")].firstMatch
    XCTAssertTrue(cancel.waitForExistence(timeout: 5), "the dialog has no Cancel")
    for _ in 0..<8 where !cancel.isHittable { dialog.swipeUp() }
    XCTAssertTrue(cancel.isHittable, "the dialog does not scroll to Cancel")
    cancel.tap()
    let title = app.staticTexts[try WriteCopy.english("liveActivity.picker.title")].firstMatch
    XCTAssertTrue(title.waitForNonExistence(timeout: 5), "the dialog is still open after Cancel")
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
    if showsActivity(texts) { return }
    let labels = activities.descendants(matching: .any).allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
    XCTFail("no Live Activity reads \(texts); the cover sheet's activities read \(labels)", file: file, line: line)
  }

  /// Whether the open cover sheet shows an activity reading every one of `texts`, reopening it as `expectActivity` does.
  static func showsActivity(_ texts: [String]) -> Bool {
    for attempt in 0..<3 {
      if attempt > 0 {
        NotificationsUI.closeNotificationCenter()
        NotificationsUI.openNotificationCenter()
      }
      if activity(texts).waitForExistence(timeout: 10) { return true }
    }
    return false
  }

  /// Answers the system's question under the first activity on the open cover sheet: "Allow Live Activities from
  /// Pulse?" after an install, and for a later activity whether to always allow them.
  static func allowIfPrompted() {
    let allow = NotificationsUI.springboard.buttons
      .matching(NSPredicate(format: "label IN {'Allow', 'Always Allow'}")).firstMatch
    guard allow.waitForExistence(timeout: 3) else { return }
    allow.tap()
    XCTAssertTrue(allow.waitForNonExistence(timeout: 5), "the system still asks whether to allow Live Activities")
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

  // MARK: Dynamic Island

  /// The activity in the Dynamic Island, compact or expanded.
  static var island: XCUIElement {
    NotificationsUI.springboard.descendants(matching: .any)
      .matching(NSPredicate(format: "identifier CONTAINS 'com.apple.chrono.WidgetRenderer-Activities'")).firstMatch
  }

  /// Sends the app to the background and expands the Island with a long press. The expanded Island stays until the next
  /// touch.
  static func expandIsland(_ app: XCUIApplication) {
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "the app is still in front")
    XCTAssertTrue(island.waitForExistence(timeout: 10), "no activity in the Dynamic Island")
    let unfollow = island.descendants(matching: .button)
      .matching(NSPredicate(format: "label BEGINSWITH 'Unfollow '")).firstMatch
    for _ in 1...3 where !unfollow.exists {
      island.press(forDuration: 1.2)
      _ = unfollow.waitForExistence(timeout: 5)
    }
    XCTAssertTrue(unfollow.exists, "the Dynamic Island did not expand")
  }

  // MARK: System text size

  /// The simulator's own text size, which Springboard and the widget extension follow; an app's launch argument does
  /// not reach them. There is no public API for it, so this calls the function the Settings app uses.
  static var systemTextSize: String {
    get throws {
      typealias Copy = @convention(c) () -> Unmanaged<CFString>?
      let copy = unsafeBitCast(try accessibilitySymbol("_AXSCopyPreferredContentSizeCategoryName"), to: Copy.self)
      // A simulator whose text size was never set has none.
      return (copy()?.takeRetainedValue() as String?) ?? UIContentSizeCategory.large.rawValue
    }
  }

  static func setSystemTextSize(_ name: String) throws {
    typealias Set = @convention(c) (CFString) -> Void
    unsafeBitCast(try accessibilitySymbol("_AXSSetPreferredContentSizeCategoryName"), to: Set.self)(name as CFString)
  }

  private static func accessibilitySymbol(_ name: String) throws -> UnsafeMutableRawPointer {
    try XCTUnwrap(dlsym(dlopen("/usr/lib/libAccessibility.dylib", RTLD_NOW), name), "no \(name) in this runtime")
  }
}
