import XCTest
import PulseKit
import PulseMock

/// Widget tap routing: a `pulse://open/…?via=glance` URL delivered through `XCUIApplication.open(_:)` (the app's
/// `onOpenURL`, as a widget tap would) switches to a saved non-active server at once with the "Switched to" banner;
/// an unknown server shows the route alert; the same URL without the marker still asks before switching; and the
/// onboarding route opens Settings with the add-server flow when servers exist.
final class WidgetTapRouteUITests: XCTestCase {
  /// A well-formed server id that is never saved.
  private static let unknownServerID = "00000000-0000-4000-8000-0000000000F7"

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 180
  }

  /// Two mocks, mock 1 active. Returns the app, the harness and `server=<id>` for the NON-active mock 0, read from
  /// the switcher row. The app's launch arguments then stop resetting state, because `XCUIApplication.open(_:)`
  /// relaunches with them: a reset would save the servers again under new ids.
  @MainActor
  private func launchTwoServers() async throws -> (XCUIApplication, MockHarness, String) {
    let harness = try await MockHarness.start(self, count: 2)
    var configuration = LaunchConfiguration(mockServers: harness.mocks.map(\.baseURL))
    let app = AppLauncher.launch(configuration)
    try await MonitoringUI.waitForLive(app)
    let server = try MonitoringUI.serverParam(app, port: harness.mocks[0].baseURL.mockPort)
    configuration.resetState = false
    app.launchArguments = configuration.arguments
    harness.clearRecordedRequests()
    return (app, harness, server)
  }

  /// Delivers `pulse://open/<pathAndQuery>` through `XCUIApplication.open(_:)`.
  @MainActor
  private func open(_ app: XCUIApplication, _ pathAndQuery: String, file: StaticString = #filePath,
                    line: UInt = #line) throws {
    app.open(try XCTUnwrap(URL(string: "pulse://open/\(pathAndQuery)"), file: file, line: line))
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15), "the app is not in the foreground after the URL",
                  file: file, line: line)
  }

  /// A glance URL naming a saved, non-active server switches without a confirmation, shows the "Switched to"
  /// banner and selects the Firing tab for that server.
  @MainActor
  func testGlanceURLForSavedNonActiveServerSwitchesWithBanner() async throws {
    let (app, harness, server) = try await launchTwoServers()

    try open(app, "alerts?tab=firing&\(server)&via=glance")
    let banner = app.element(Identifiers.switchBanner)
    XCTAssertTrue(banner.waitForExistence(timeout: 20), "no \"Switched to\" banner after a glance URL")
    XCTAssertTrue(banner.label.contains("Switched to"), "the switch banner reads '\(banner.label)'")
    XCTAssertFalse(app.staticTexts["Switch server?"].exists, "a glance URL asked before switching")

    MonitoringUI.expect(app, Identifiers.alertsFiringList, timeout: 15)
    XCTAssertTrue(try app.sectionTab("alerts").isSelected, "the Alerts section is not selected")
    let firing = app.segmentedControls.firstMatch.buttons["Firing"]
    XCTAssertTrue(firing.waitForExistence(timeout: 5), "no Firing tab")
    XCTAssertTrue(firing.isSelected, "the Firing tab is not selected")
    let read = try await harness.waitForRequest(.alerts, on: harness.mocks[0], timeout: 15)
    XCTAssertNotNil(read, "the glance URL's server was not read after the switch")
    XCTAssertFalse(app.staticTexts["Switch server?"].exists, "a switch confirmation appeared late")
  }

  /// A glance URL naming a server that is not saved shows the route alert's unknown-server message.
  @MainActor
  func testGlanceURLForUnknownServerShowsUnknownServerAlert() async throws {
    let (app, _, _) = try await launchTwoServers()

    try open(app, "alerts?tab=firing&server=\(Self.unknownServerID)&via=glance")
    MonitoringUI.dismissRouteAlert(app, message: "isn't saved in Pulse")
    XCTAssertFalse(app.element(Identifiers.switchBanner).exists, "an unknown server switched")
  }

  /// The same URL without `via=glance` is an external link: it asks before switching.
  @MainActor
  func testExternalURLForNonActiveServerAsksBeforeSwitching() async throws {
    let (app, harness, server) = try await launchTwoServers()

    try open(app, "alerts?tab=firing&\(server)")
    MonitoringUI.answerSwitch(app, "Switch")
    let read = try await harness.waitForRequest(.alerts, on: harness.mocks[0], timeout: 15)
    XCTAssertNotNil(read, "the confirmed link's server was not read")
    MonitoringUI.expect(app, Identifiers.alertsFiringList, timeout: 15)
  }

  /// With servers saved, the onboarding glance URL opens Settings with the add-server flow presented.
  @MainActor
  func testOnboardingURLWithServersOpensAddServer() async throws {
    let (app, _, _) = try await launchTwoServers()

    try open(app, "onboarding?via=glance")
    XCTAssertTrue(app.element(Identifiers.addServerRoot).waitForExistence(timeout: 20),
                  "the add-server flow is not presented")
    XCTAssertTrue(try app.sectionTab("settings").isSelected, "Settings is not selected under the add-server flow")
    let cancel = app.buttons[Identifiers.addServerCancel]
    XCTAssertTrue(cancel.waitForExistence(timeout: 5), "the add-server flow has no Cancel")
    cancel.tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 10),
                  "Settings is not shown after the add-server flow closes")
  }
}
