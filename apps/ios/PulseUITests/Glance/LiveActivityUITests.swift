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

    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.liveAlertName])
  }

  /// An update pushed to the followed activity: the cover sheet shows who acknowledged the alert.
  @MainActor
  func testDebugUpdateChangesActivity() async throws {
    let (_, app) = try await launchAndFollow()
    try apply(event: "update", status: "acknowledged", to: app)
    MonitoringUI.expect(app, "glance.following")

    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.fixtureAlertName, "Acknowledged by Example Operator"])
  }

  /// A resolved end: the cover sheet keeps the resolved activity, and detail offers Follow again.
  @MainActor
  func testResolveEndsActivity() async throws {
    let (_, app) = try await launchAndFollow()
    try apply(event: "end", status: "resolved", to: app)
    MonitoringUI.expect(app, "glance.follow", timeout: 10)
    XCTAssertFalse(app.element("glance.following").exists, "detail still shows Following after the end")

    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.fixtureAlertName, "Resolved"])
  }

  /// Content past its stale date: the cover sheet says "Not current" and withdraws the Acknowledge button it offered
  /// while the same firing alert was current.
  @MainActor
  func testStaleShowsNotCurrent() async throws {
    let (_, app) = try await launchAndFollow()
    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.liveAlertName])
    let acknowledge = LiveActivityUI.activityButton("Acknowledge ")
    XCTAssertTrue(acknowledge.waitForExistence(timeout: 10), "the current activity offers no Acknowledge")
    XCTAssertFalse(LiveActivityUI.activity(["Not current"]).exists, "the new activity is already stale")
    NotificationsUI.closeNotificationCenter()

    try apply(event: "update", status: "firing", to: app)
    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.fixtureAlertName, "Not current"])
    XCTAssertTrue(LiveActivityUI.activityButton("Unfollow ").exists, "the stale activity has no Unfollow")
    XCTAssertFalse(acknowledge.exists, "the stale activity still offers Acknowledge")
  }

  /// A fourth follow asks which alert to stop following. Picking one stops it on the server before the fourth is
  /// registered; Cancel sends nothing and leaves the alert unfollowed.
  @MainActor
  func testFourthFollowShowsPicker() async throws {
    executionTimeAllowance = 420
    let fingerprints = try MonitoringUI.typicalAlertFingerprints()
    XCTAssertEqual(fingerprints.count, 4, "the typical alerts are no longer four")
    let (harness, app) = try await LiveActivityUI.launch(self, alerts: Self.allFiring())
    for fingerprint in fingerprints.prefix(3) { try LiveActivityUI.follow(fingerprint, in: app) }
    let followed = try await harness.primary.followedFingerprints()
    XCTAssertEqual(Set(followed), Set(fingerprints.prefix(3)))

    // Pick the first: its DELETE, then the fourth's PUT.
    harness.clearRecordedRequests()
    try LiveActivityUI.tapFollow(fingerprints[3], in: app)
    try expectPicker(app, listing: Array(fingerprints.prefix(3)))
    let asked = try await followRequests(harness)
    XCTAssertEqual(asked, [], "the server was asked before a choice")
    Self.pickerRow(app, fingerprints[0]).tap()
    MonitoringUI.expect(app, "glance.following", timeout: 15)
    let replaced = try await followRequests(harness)
    XCTAssertEqual(replaced, ["DELETE \(Self.followPath(fingerprints[0]))", "PUT \(Self.followPath(fingerprints[3]))"])

    // The first alert is now the one over the limit: cancel.
    harness.clearRecordedRequests()
    try LiveActivityUI.tapFollow(fingerprints[0], in: app)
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

    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.liveAlertName])
    let unfollow = LiveActivityUI.activityButton("Unfollow \(Self.liveAlertName)")
    XCTAssertTrue(unfollow.waitForExistence(timeout: 10), "the activity has no Unfollow")
    unfollow.tap()
    XCTAssertTrue(LiveActivityUI.activities.firstMatch.waitForNonExistence(timeout: 10),
                  "the activity is still on the cover sheet")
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
    let (harness, app) = try await LiveActivityUI.launch(self, mocks: 2)
    // The push server is the first mock; the launch leaves the last one active.
    MonitoringUI.switchServer(app, toPort: harness.mocks[0].baseURL.mockPort)
    try await MonitoringUI.waitForLive(app)
    try LiveActivityUI.follow(Self.fingerprint, in: app)
    MonitoringUI.back(app)
    MonitoringUI.switchServer(app, toPort: harness.mocks[1].baseURL.mockPort)
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).exists, "detail is still open before the tap")

    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.liveAlertName])
    LiveActivityUI.activity([Self.liveAlertName]).tap()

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
    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.liveAlertName])
    NotificationsUI.closeNotificationCenter()
    app.activate()
    harness.clearRecordedRequests()

    MonitoringUI.reveal(app, "glance.unfollow").tap()
    MonitoringUI.expect(app, "glance.follow")
    try await expectUnfollowed(harness)

    LiveActivityUI.showCoverSheet()
    XCTAssertTrue(LiveActivityUI.activities.firstMatch.waitForNonExistence(timeout: 10),
                  "the activity is still on the cover sheet")
  }

  // MARK: Follow and update

  /// Launches with one mock and follows the alert from its detail.
  @MainActor
  private func launchAndFollow() async throws -> (MockHarness, XCUIApplication) {
    let (harness, app) = try await LiveActivityUI.launch(self)
    try LiveActivityUI.follow(Self.fingerprint, in: app)
    return (harness, app)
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
    let names = try LiveActivityUI.alertNames()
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
}
