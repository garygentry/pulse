import XCTest
import PulseKit
import PulseMock

/// A connect link that arrives while the router's "Switch server?" question is open: the question closes unanswered
/// and onboarding's confirmation comes up with its content and nothing on top of it or left under it. Nothing is
/// saved until the operator confirms.
///
/// This is the one case where the app takes a presentation down and presents the next in the same turn. The link is
/// delivered through the system, never with a tap in the app: with an alert up, a tap makes XCUITest press the
/// alert's Cancel first, which is not what an arriving link does.
final class LinkOverPresentationUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 180
  }

  @MainActor
  func testConnectLinkOverSwitchQuestion() async throws {
    // Two mocks; the second is active.
    let harness = try await MockHarness.start(self, count: 2)
    let app = try await MonitoringUI.launchLive(harness)

    // An external link to the server that is not active asks before it switches.
    let other = try MonitoringUI.serverParam(app, port: harness.mocks[0].baseURL.mockPort)
    try MonitoringUI.deliver(app, "alerts?tab=firing&\(other)")
    let question = app.staticTexts["Switch server?"]
    XCTAssertTrue(question.waitForExistence(timeout: 10), "no switch question")

    try NotificationsUI.deliverPairLink(app, "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com")

    let sheet = app.element(Identifiers.confirmSheet)
    XCTAssertTrue(sheet.waitForExistence(timeout: 15), "no confirmation sheet for the link")
    let address = app.element(Identifiers.confirmAddress)
    XCTAssertTrue(address.waitForExistence(timeout: 5), "the confirmation sheet came up without its address")
    XCTAssertTrue(address.label.contains("pulse.example.com"), "confirm address \(address.label)")
    XCTAssertTrue(question.waitForNonExistence(timeout: 5), "the switch question is still on screen")
    let cancel = app.buttons[Identifiers.confirmCancel]
    XCTAssertTrue(cancel.waitForExistence(timeout: 5) && cancel.isHittable, "the confirmation's Cancel cannot be tapped")
    // Still there a moment later: a sheet presented over a dialog that is leaving can be torn down with it.
    try await Task.sleep(for: .seconds(2))
    XCTAssertTrue(address.exists && cancel.isHittable, "the confirmation went away again")

    cancel.tap()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the confirmation did not close")
    try await Task.sleep(for: .seconds(2))
    // A sheet on top hides what is under it from the test, so look again once it has closed.
    XCTAssertFalse(question.exists, "the switch question was left under the confirmation")

    // The link was not confirmed: the same two servers are saved.
    try app.sectionTab("settings").tap()
    for mock in harness.mocks {
      XCTAssertTrue(app.serverRows(port: mock.baseURL.mockPort).firstMatch.waitForExistence(timeout: 10),
                    "a saved server is gone")
    }
    XCTAssertEqual(MonitoringUI.distinctCount(app, prefix: Identifiers.serverRowPrefix), harness.mocks.count,
                   "the link saved a server without a confirmation")
  }
}
