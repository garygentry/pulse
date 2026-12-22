import XCTest
import PulseKit
import PulseMock

/// Live Activities for a followed alert: Follow starts one and registers it with the server, an update changes it, a
/// resolved end finishes it and returns detail to Follow, and content past its stale date reads "Not current". A fourth
/// follow asks which alert to stop, Unfollow works from the activity and from detail, and a tap opens the alert.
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

  /// A fourth follow asks which alert to stop following. Picking one stops it on the server before the fourth is
  /// registered; Cancel sends nothing and leaves the alert unfollowed.
  @MainActor
  func testFourthFollowShowsPicker() async throws {
    executionTimeAllowance = 420
    let fingerprints = try MonitoringUI.typicalAlertFingerprints()
    XCTAssertEqual(fingerprints.count, 4, "the typical alerts are no longer four")
    let (harness, app) = try await launch(alerts: Self.allFiring())
    for fingerprint in fingerprints.prefix(3) { try follow(fingerprint, in: app) }
    let followed = try await harness.primary.followedFingerprints()
    XCTAssertEqual(Set(followed), Set(fingerprints.prefix(3)))

    // Pick the first: its DELETE, then the fourth's PUT.
    harness.clearRecordedRequests()
    try tapFollow(fingerprints[3], in: app)
    try expectPicker(app, listing: Array(fingerprints.prefix(3)))
    let asked = try await followRequests(harness)
    XCTAssertEqual(asked, [], "the server was asked before a choice")
    Self.pickerRow(app, fingerprints[0]).tap()
    MonitoringUI.expect(app, "glance.following", timeout: 15)
    let replaced = try await followRequests(harness)
    XCTAssertEqual(replaced, ["DELETE \(Self.followPath(fingerprints[0]))", "PUT \(Self.followPath(fingerprints[3]))"])

    // The first alert is now the one over the limit: cancel.
    harness.clearRecordedRequests()
    try tapFollow(fingerprints[0], in: app)
    try expectPicker(app, listing: Array(fingerprints.dropFirst()))
    try cancelPicker(app)
    MonitoringUI.expect(app, "glance.follow")
    XCTAssertFalse(app.element("glance.following").waitForExistence(timeout: 3), "Cancel still followed the alert")
    // The controller answers no Follow while a choice is open, so the dialog reopens only if Cancel reached it.
    MonitoringUI.reveal(app, "glance.follow").tap()
    try expectPicker(app, listing: Array(fingerprints.dropFirst()))
    try cancelPicker(app)
    let cancelled = try await followRequests(harness)
    XCTAssertEqual(cancelled, [], "Cancel sent a follow request")
    let kept = try await harness.primary.followedFingerprints()
    XCTAssertEqual(Set(kept), Set(fingerprints.dropFirst()))
  }

  /// Unfollow on the activity itself: the activity goes away, the server is told, and detail offers Follow again.
  @MainActor
  func testUnfollowFromActivity() async throws {
    let (harness, app) = try await launchAndFollow()
    harness.clearRecordedRequests()

    showCoverSheet()
    expectActivity([Self.liveAlertName])
    let unfollow = Self.activityButton("Unfollow \(Self.liveAlertName)")
    XCTAssertTrue(unfollow.waitForExistence(timeout: 10), "the activity has no Unfollow")
    unfollow.tap()
    XCTAssertTrue(Self.activities.firstMatch.waitForNonExistence(timeout: 10), "the activity is still on the cover sheet")
    try await expectUnfollowed(harness)

    NotificationsUI.closeNotificationCenter()
    app.activate()
    MonitoringUI.expect(app, "glance.follow")
    XCTAssertFalse(app.element("glance.following").exists, "detail still shows Following after Unfollow")
  }

  /// A tap on the activity opens its alert on its own server. Another server is active when it is tapped, so the app
  /// has to switch, and it does so without asking: only a link from Pulse's own surfaces may.
  @MainActor
  func testTapOpensDetail() async throws {
    let (harness, app) = try await launch(mocks: 2)
    // The push server is the first mock; the launch leaves the last one active.
    MonitoringUI.switchServer(app, toPort: harness.mocks[0].baseURL.mockPort)
    try await MonitoringUI.waitForLive(app)
    try follow(Self.fingerprint, in: app)
    MonitoringUI.back(app)
    MonitoringUI.switchServer(app, toPort: harness.mocks[1].baseURL.mockPort)
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).exists, "detail is still open before the tap")

    showCoverSheet()
    expectActivity([Self.liveAlertName])
    Self.activity([Self.liveAlertName]).tap()

    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "tapping the activity did not open the app")
    XCTAssertTrue(app.element(Identifiers.switchBanner).waitForExistence(timeout: 15), "no \"Switched to\" banner")
    XCTAssertFalse(app.staticTexts["Switch server?"].exists, "the tap asked before switching")
    MonitoringUI.expect(app, Identifiers.alertDetailRoot, timeout: 15)
    let name = MonitoringUI.expect(app, Identifiers.alertDetailName)
    XCTAssertTrue(name.label.contains(Self.liveAlertName), "detail shows '\(name.label)'")
    // Only the push server's detail has a Follow control, and only the followed alert reads Following.
    MonitoringUI.reveal(app, "glance.following")
  }

  /// Unfollow in detail: the server is told, detail offers Follow again and the activity is gone.
  @MainActor
  func testUnfollowFromDetail() async throws {
    let (harness, app) = try await launchAndFollow()
    showCoverSheet()
    expectActivity([Self.liveAlertName])
    NotificationsUI.closeNotificationCenter()
    app.activate()
    harness.clearRecordedRequests()

    MonitoringUI.reveal(app, "glance.unfollow").tap()
    MonitoringUI.expect(app, "glance.follow")
    try await expectUnfollowed(harness)

    showCoverSheet()
    XCTAssertTrue(Self.activities.firstMatch.waitForNonExistence(timeout: 10), "the activity is still on the cover sheet")
  }

  // MARK: Follow and update

  /// Launches with one mock and follows the alert from its detail.
  @MainActor
  private func launchAndFollow() async throws -> (MockHarness, XCUIApplication) {
    let (harness, app) = try await launch()
    try follow(Self.fingerprint, in: app)
    return (harness, app)
  }

  /// Launches with the first of `mocks` paired as the push server (writes and Live Activities available), every mock
  /// serving `alerts` when given. Starts from a cover sheet with no Pulse activity.
  @MainActor
  private func launch(mocks: Int = 1, alerts: Data? = nil) async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(
      self, count: mocks, configuration: .init(controlRoutes: true, pushCapability: true, writes: .available))
    if let alerts { try await harness.overrideBody(alerts, for: .alerts) }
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
    app.activate()
    return (harness, app)
  }

  /// Opens the alert's detail on the active server and follows it.
  @MainActor
  private func follow(_ fingerprint: String, in app: XCUIApplication) throws {
    try tapFollow(fingerprint, in: app)
    MonitoringUI.expect(app, "glance.following", timeout: 15)
  }

  /// Opens the alert's detail on the active server and taps Follow.
  @MainActor
  private func tapFollow(_ fingerprint: String, in app: XCUIApplication) throws {
    let name = try XCTUnwrap(Self.alertNames()[fingerprint])
    // Delivered to the running app: `XCUIApplication.open(_:)` would relaunch it.
    try MonitoringUI.deliver(app, "alert?fp=\(fingerprint)")
    // An earlier alert's detail may still be showing, so wait for this one's name.
    let title = app.descendants(matching: .any).matching(identifier: Identifiers.alertDetailName)
      .matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 10), "detail does not show \(name)")
    MonitoringUI.reveal(app, "glance.follow").tap()
  }

  /// The typical alerts, every one of them firing: four, one more than a device can follow.
  private static func allFiring() throws -> Data {
    try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        alert["state"] = "firing"
        alert["silencedBy"] = [String]()
        alert["inhibitedBy"] = [String]()
      }
    }
  }

  /// The typical alerts' names by fingerprint.
  private static func alertNames() throws -> [String: String] {
    let alerts = try MonitoringUI.fixture(.alerts)["alerts"] as? [[String: Any]] ?? []
    return Dictionary(uniqueKeysWithValues: alerts.compactMap { alert in
      guard let fingerprint = alert["fingerprint"] as? String, let name = alert["name"] as? String else { return nil }
      return (fingerprint, name)
    })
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

  // MARK: Follow requests

  private static func followPath(_ fingerprint: String) -> String { "/api/push/device/follows/\(fingerprint)" }

  /// The follow and unfollow requests the push server received, in order, as "METHOD path".
  @MainActor
  private func followRequests(_ harness: MockHarness) async throws -> [String] {
    try await harness.primary.recordedRequests()
      .filter { $0.target.hasPrefix(Self.followPath("")) }
      .map { "\($0.method) \($0.target)" }
  }

  /// Waits for the alert's unfollow and checks that it was the only follow request and left nothing followed.
  @MainActor
  private func expectUnfollowed(_ harness: MockHarness) async throws {
    let request = try await harness.waitForPush(.unfollow, status: 204, timeout: 10)
    XCTAssertNotNil(request, "the server was not told to stop following")
    let requests = try await followRequests(harness)
    XCTAssertEqual(requests, ["DELETE \(Self.followPath(Self.fingerprint))"])
    let followed = try await harness.primary.followedFingerprints()
    XCTAssertEqual(followed, [])
  }

  // MARK: Picker

  /// The picker's row for a followed alert. A dialog can expose its button more than once.
  @MainActor
  private static func pickerRow(_ app: XCUIApplication, _ fingerprint: String) -> XCUIElement {
    app.buttons.matching(identifier: "glance.follow.picker.\(fingerprint)").firstMatch
  }

  /// Waits for the "Stop following which alert?" dialog and checks its message and rows.
  @MainActor
  private func expectPicker(_ app: XCUIApplication, listing fingerprints: [String]) throws {
    let title = app.staticTexts[try WriteCopy.english("liveActivity.picker.title")].firstMatch
    XCTAssertTrue(title.waitForExistence(timeout: 10), "the stop-following dialog did not open")
    let message = app.staticTexts[try WriteCopy.english("liveActivity.picker.message")].firstMatch
    XCTAssertTrue(message.exists, "the dialog does not name the limit")
    let names = try Self.alertNames()
    for fingerprint in fingerprints {
      let row = Self.pickerRow(app, fingerprint)
      XCTAssertTrue(row.exists, "the dialog does not list \(fingerprint)")
      XCTAssertTrue(row.label.hasPrefix(try XCTUnwrap(names[fingerprint])), "the row reads '\(row.label)'")
    }
    let rows = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'glance.follow.picker.'"))
    XCTAssertEqual(Set(rows.allElementsBoundByIndex.map(\.identifier)),
                   Set(fingerprints.map { "glance.follow.picker.\($0)" }), "the dialog lists other alerts")
  }

  /// Cancels the open dialog. The system presents it as a popover, which has no Cancel button of its own: a tap outside
  /// runs the dialog's Cancel action.
  @MainActor
  private func cancelPicker(_ app: XCUIApplication) throws {
    let outside = app.descendants(matching: .any)["PopoverDismissRegion"].firstMatch
    XCTAssertTrue(outside.waitForExistence(timeout: 5), "the dialog is not a popover")
    outside.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.15)).tap()
    let title = app.staticTexts[try WriteCopy.english("liveActivity.picker.title")].firstMatch
    XCTAssertTrue(title.waitForNonExistence(timeout: 5), "the dialog is still open after Cancel")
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
