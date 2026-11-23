import XCTest
import PulseKit
import PulseMock

/// The first UI tests: the app reaches an in-process mock over loopback and goes live, and an external connect link
/// asks for confirmation before anything is saved.
final class SmokeTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Proves the in-process mock design: the runner's loopback listener is reachable from the app, plain HTTP to
  /// loopback is admitted in Debug, chunked SSE arrives incrementally, and the debug add goes through the pipeline.
  @MainActor
  func testSpikeAppReachesInProcessMock() async throws {
    let harness = try await MockHarness.start(self)
    let mock = harness.primary
    let app = AppLauncher.launch(LaunchConfiguration(mockServers: [mock.baseURL]))

    // 1. The handshake carries the client announcement.
    let session = try await harness.waitForRequest(.session, timeout: 10)
    let sessionRecord = try XCTUnwrap(session, "the mock received no GET /api/session")
    XCTAssertEqual(sessionRecord.method, "GET")
    XCTAssertEqual(sessionRecord.headers[ClientAnnouncement.clientHeader.lowercased()], ClientAnnouncement.clientName)

    // 2. The live stream is opened.
    let events = try await harness.waitForRequest(.events, timeout: 10)
    let eventsRecord = try XCTUnwrap(events, "the mock received no GET /api/events")
    XCTAssertEqual(eventsRecord.method, "GET")

    // 3. The chrome shows the live state and the server; the Overview reads from this mock and shows its data.
    let chrome = app.descendants(matching: .any)[Identifiers.chromeServer]
    XCTAssertTrue(chrome.waitForExistence(timeout: 10), "the chrome's server button is missing")
    wait(for: chrome, labelMatching: "label CONTAINS %@", argument: StateText.live, timeout: 10)
    let host = try XCTUnwrap(mock.baseURL.host)
    XCTAssertTrue(chrome.label.contains(host), "the chrome \(chrome.label) lacks the nickname \(host)")
    XCTAssertTrue(app.descendants(matching: .any)[Identifiers.overviewRoot].waitForExistence(timeout: 5),
                  "the Overview is not shown")
    let overview = try await harness.waitForRequest(.overview, timeout: 10)
    XCTAssertNotNil(overview, "the mock received no GET /api/overview")
    let lastUpdated = app.descendants(matching: .any)[Identifiers.overviewLastUpdated]
    XCTAssertTrue(lastUpdated.waitForExistence(timeout: 10), "the Overview shows no data")

    // 4. A tick that changes the overview makes the app read it again, and the Overview still shows data.
    harness.clearRecordedRequests()
    _ = try await mock.emitTick(changing: [.overview])
    let refetch = try await harness.waitForRequest(.overview, timeout: 5)
    XCTAssertNotNil(refetch, "the tick caused no GET /api/overview")
    XCTAssertTrue(lastUpdated.waitForExistence(timeout: 5), "the Overview lost its data after the tick")

    // 5. Diagnostics shows the handshake: the server's contract version and its capabilities.
    try app.sectionTab("settings").tap()
    let row = app.descendants(matching: .any)[Identifiers.settingsDiagnosticsRow]
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row")
    row.tap()
    let contract = app.descendants(matching: .any)[Identifiers.diagnosticsServerContract]
    XCTAssertTrue(contract.waitForExistence(timeout: 5), "Diagnostics shows no server contract")
    XCTAssertTrue(contract.label.contains("1."), "the server contract row \(contract.label) shows no version")
    XCTAssertTrue(app.descendants(matching: .any)[Identifiers.diagnosticsCapabilities].exists,
                  "Diagnostics shows no capabilities")
  }

  /// An externally delivered connect link shows the confirm sheet; Cancel saves nothing.
  @MainActor
  func testExternalConnectLinkAsksForConfirmation() throws {
    let app = AppLauncher.launch()
    XCTAssertTrue(app.descendants(matching: .any)[Identifiers.onboardingRoot].waitForExistence(timeout: 10),
                  "onboarding is not shown with no saved servers")

    app.open(try XCTUnwrap(URL(string: "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com")))

    let sheet = app.descendants(matching: .any)[Identifiers.confirmSheet]
    XCTAssertTrue(sheet.waitForExistence(timeout: 10), "no confirmation sheet for the external connect link")
    let address = app.descendants(matching: .any)[Identifiers.confirmAddress]
    XCTAssertTrue(address.waitForExistence(timeout: 5))
    XCTAssertTrue(address.label.contains("pulse.example.com"), "confirm address \(address.label)")

    app.buttons[Identifiers.confirmCancel].tap()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the confirm sheet did not close")
    XCTAssertTrue(app.descendants(matching: .any)[Identifiers.onboardingRoot].waitForExistence(timeout: 5),
                  "Cancel did not leave onboarding")
    XCTAssertFalse(app.descendants(matching: .any)[Identifiers.overviewRoot].exists, "a server was saved")
  }

  /// The first run is onboarding alone: no tab bar, no Settings.
  @MainActor
  func testFirstRunShowsOnlyOnboarding() throws {
    let app = AppLauncher.launch()
    XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")
    XCTAssertTrue(app.element(Identifiers.onboardingEnterAddress).exists, "onboarding offers no manual entry")
    XCTAssertFalse(app.tabBars.firstMatch.exists, "the first run shows a tab bar")
    XCTAssertFalse(app.element(Identifiers.tab("settings")).exists, "the first run shows a Settings tab")
    XCTAssertFalse(app.element(Identifiers.settingsRoot).exists, "the first run shows Settings")
    XCTAssertFalse(app.buttons["Settings"].exists, "the first run offers a Settings button")
  }

  /// Each camera permission that rules out scanning shows its card, "Open Settings" and manual entry.
  /// The simulated permission applies to the stub scanner, which is selected by a stub payload.
  @MainActor
  func testCameraPermissionCards() throws {
    for permission in ["denied", "restricted", "unavailable"] {
      var configuration = LaunchConfiguration()
      configuration.stubScannerPayloads = ["hello"]
      configuration.stubCameraPermission = permission
      let app = AppLauncher.launch(configuration)
      XCTAssertTrue(app.element(Identifiers.cameraPermission(permission)).waitForExistence(timeout: 10),
                    "no \(permission) camera card")
      XCTAssertTrue(app.element(Identifiers.cameraOpenSettings).exists, "the \(permission) card has no Open Settings")
      XCTAssertTrue(app.element(Identifiers.onboardingEnterAddress).exists,
                    "manual entry is not offered with the camera \(permission)")
      XCTAssertFalse(app.element(Identifiers.scanViewfinder).exists, "the viewfinder is shown with the camera \(permission)")
      app.terminate()
    }
  }

  /// Waits until `element`'s attributes satisfy `format`.
  private func wait(for element: XCUIElement, labelMatching format: String, argument: String? = nil,
                    timeout: TimeInterval, file: StaticString = #filePath, line: UInt = #line) {
    let predicate = argument.map { NSPredicate(format: format, $0) } ?? NSPredicate(format: format)
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
    let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
    XCTAssertEqual(result, .completed, "\(element.identifier) label stayed \(element.label)", file: file, line: line)
  }
}
