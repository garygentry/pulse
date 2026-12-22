import XCTest
import PulseKit
import PulseMock

/// Live Activities for a followed alert: Follow starts one and registers it with the server, an update changes it, a
/// resolved end finishes it and returns detail to Follow, and content past its stale date reads "Not current".
///
/// The activity is read from Springboard's cover sheet, where the banner's text rows are one element carrying the
/// combined VoiceOver label and each button is its own element. Pushes are replaced by the Debug link
/// `pulse://debug/live-activity?scenario=…`, which applies a contract fixture to the running activity, and the
/// activity's push token is the Debug app's all-zero synthetic token.
final class LiveActivityUITests: XCTestCase {
  /// A firing alert of the mock's alerts payload, and its name there.
  private static let fingerprint = "0000000000000001"
  private static let liveAlertName = "HostDown"
  /// The alert name in the `push-live-activity` fixtures.
  private static let fixtureAlertName = "ExampleHostDown"

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 240
  }

  // MARK: Cases

  /// Follow: detail shows Following, the server gets one follow with the activity's token, and the cover sheet shows
  /// the alert.
  @MainActor
  func testFollowStartsActivity() async throws {
    let (harness, _) = try await launchAndFollow()

    let path = "/api/push/device/follows/\(Self.fingerprint)"
    let follows = try await harness.primary.recordedRequests().filter {
      $0.method == "PUT" && $0.target.hasPrefix("/api/push/device/follows/")
    }
    XCTAssertEqual(follows.map(\.target), [path], "not exactly one follow for the alert")
    let follow = try XCTUnwrap(follows.first)
    XCTAssertEqual(follow.status, 200)
    let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(follow.redactedBody)) as? [String: Any])
    XCTAssertEqual(body["activityToken"] as? String, "…000000")
    let followed = try await harness.primary.followedFingerprints()
    XCTAssertEqual(followed, [Self.fingerprint])

    showCoverSheet()
    expectActivity([Self.liveAlertName])
  }

  /// An update pushed to the followed activity: the cover sheet shows who acknowledged the alert.
  @MainActor
  func testDebugUpdateChangesActivity() async throws {
    let (_, app) = try await launchAndFollow()
    try apply(event: "update", status: "acknowledged", to: app)
    MonitoringUI.expect(app, "glance.following")

    showCoverSheet()
    expectActivity([Self.fixtureAlertName, "Acknowledged by Example Operator"])
  }

  /// A resolved end: the cover sheet keeps the resolved activity, and detail offers Follow again.
  @MainActor
  func testResolveEndsActivity() async throws {
    let (_, app) = try await launchAndFollow()
    try apply(event: "end", status: "resolved", to: app)
    MonitoringUI.expect(app, "glance.follow", timeout: 10)
    XCTAssertFalse(app.element("glance.following").exists, "detail still shows Following after the end")

    showCoverSheet()
    expectActivity([Self.fixtureAlertName, "Resolved"])
  }

  /// Content past its stale date: the cover sheet says "Not current" and withdraws the Acknowledge button it offered
  /// while the same firing alert was current.
  @MainActor
  func testStaleShowsNotCurrent() async throws {
    let (_, app) = try await launchAndFollow()
    showCoverSheet()
    expectActivity([Self.liveAlertName])
    let acknowledge = Self.activityButton("Acknowledge ")
    XCTAssertTrue(acknowledge.waitForExistence(timeout: 10), "the current activity offers no Acknowledge")
    XCTAssertFalse(Self.activity(["Not current"]).exists, "the new activity is already stale")
    NotificationsUI.closeNotificationCenter()

    try apply(event: "update", status: "firing", to: app)
    showCoverSheet()
    expectActivity([Self.fixtureAlertName, "Not current"])
    XCTAssertTrue(Self.activityButton("Unfollow ").exists, "the stale activity has no Unfollow")
    XCTAssertFalse(acknowledge.exists, "the stale activity still offers Acknowledge")
  }

  // MARK: Follow and update

  /// Launches with one mock paired as the push server (writes and Live Activities available), opens the alert's
  /// detail and follows it. Starts from a cover sheet with no Pulse activity.
  @MainActor
  private func launchAndFollow() async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(
      self, configuration: .init(controlRoutes: true, pushCapability: true, writes: .available))
    NotificationsScreens.clearPushState(after: self, using: harness)
    // An ended activity stays on the cover sheet for 15 minutes, across tests and launches. This block runs before the
    // one above, while the app is still running: the system starts a terminated app in the background to tell it that
    // its activity ended, and the next test's launch would then attach to that process, without its launch arguments.
    addTeardownBlock { @MainActor in
      Self.clearActivities()
      NotificationsUI.closeNotificationCenter()
    }
    // The launch ends activities an earlier run left active; the ended ones are then cleared.
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = ["available"]
    }
    Self.clearActivities()
    XCTAssertFalse(Self.activities.firstMatch.exists, "the cover sheet still lists an earlier activity")
    NotificationsUI.closeNotificationCenter()

    // Delivered to the running app: `XCUIApplication.open(_:)` would relaunch it.
    try MonitoringUI.deliver(app, "alert?fp=\(Self.fingerprint)")
    MonitoringUI.expect(app, Identifiers.alertDetailRoot)
    MonitoringUI.reveal(app, "glance.follow").tap()
    MonitoringUI.expect(app, "glance.following", timeout: 15)
    return (harness, app)
  }

  /// Applies the contract's Live Activity fixture with `event` and `status` to the running app's activity. Every
  /// fixture's stale date has passed, so the applied content is also stale.
  @MainActor
  private func apply(event: String, status: String, to app: XCUIApplication) throws {
    let scenario = try Self.scenario(event: event, status: status)
    try NotificationsUI.deliverPairLink(app, "pulse://debug/live-activity?scenario=\(scenario)")
  }

  /// The name, in the contract index, of the plain `push-live-activity` payload with `event` and `status`: the one for
  /// the fixtures' usual alert, with no member unknown to this contract version.
  private static func scenario(event: String, status: String) throws -> String {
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

  // MARK: Cover sheet

  /// Sends the app to the background and opens the cover sheet.
  @MainActor
  private func showCoverSheet() {
    XCUIDevice.shared.press(.home)
    NotificationsUI.openNotificationCenter()
  }

  /// The Live Activity banners on the cover sheet. Pulse is the only app on the test simulator that starts any.
  @MainActor
  private static var activities: XCUIElementQuery {
    NotificationsUI.springboard.descendants(matching: .any).matching(identifier: "activity-content-view")
  }

  /// The text rows of an activity whose combined label contains every one of `texts`.
  @MainActor
  private static func activity(_ texts: [String]) -> XCUIElement {
    let labels = texts.map { NSPredicate(format: "label CONTAINS %@", $0) }
    return activities.descendants(matching: .any)
      .matching(NSCompoundPredicate(andPredicateWithSubpredicates: labels)).firstMatch
  }

  /// The activity's button whose label starts with `prefix` ("Acknowledge {name}", "Unfollow {name}").
  @MainActor
  private static func activityButton(_ prefix: String) -> XCUIElement {
    activities.descendants(matching: .button).matching(NSPredicate(format: "label BEGINSWITH %@", prefix)).firstMatch
  }

  /// Waits for an activity reading every one of `texts` on the open cover sheet. Right after an install Springboard can
  /// open the cover sheet with a blank cell in the activity's place and leave it blank, so it is reopened twice.
  @MainActor
  private func expectActivity(_ texts: [String], file: StaticString = #filePath, line: UInt = #line) {
    for attempt in 0..<3 {
      if attempt > 0 {
        NotificationsUI.closeNotificationCenter()
        NotificationsUI.openNotificationCenter()
      }
      if Self.activity(texts).waitForExistence(timeout: 10) { return }
    }
    let labels = Self.activities.descendants(matching: .any).allElementsBoundByIndex.map(\.label).filter { !$0.isEmpty }
    XCTFail("no Live Activity reads \(texts); the cover sheet's activities read \(labels)", file: file, line: line)
  }

  /// Opens the cover sheet and removes every activity on it with its "Clear" swipe action.
  @MainActor
  private static func clearActivities() {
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
