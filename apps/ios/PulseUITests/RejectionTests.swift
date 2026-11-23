import XCTest
import PulseKit
import PulseMock

/// Invalid addresses and connect links, typed in manual entry or delivered from outside the app, show the matching
/// rejection message and save nothing. Validation is the same in Debug as in Release, even for the debug mock's own
/// loopback address.
final class RejectionTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  // MARK: Scanning

  /// A scanned code that is not a connect link shows the scan's wrong-scheme message; the next code, a valid link,
  /// opens the confirm sheet, and Cancel returns to scanning with nothing saved.
  @MainActor
  func testScannedWrongSchemeThenLinkAsksForConfirmation() async throws {
    var configuration = LaunchConfiguration()
    // The stub reads one code a second. Repeating the non-Pulse code keeps its message up for a few seconds (it stays
    // until a different code is accepted), long enough to observe before the link arrives.
    configuration.stubScannerPayloads = Array(repeating: "hello", count: 4)
      + ["pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com"]
    let app = AppLauncher.launch(configuration)
    XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")

    XCTAssertTrue(app.element(Identifiers.rejection("link.wrongScheme.scan")).waitForExistence(timeout: 10),
                  "the scanned non-Pulse code shows no wrong-scheme message")
    let sheet = app.element(Identifiers.confirmSheet)
    XCTAssertTrue(sheet.waitForExistence(timeout: 10), "the scanned connect link opens no confirm sheet")
    XCTAssertTrue(app.element(Identifiers.confirmAddress).label.contains("pulse.example.com"),
                  "the confirm sheet names \(app.element(Identifiers.confirmAddress).label)")

    app.buttons[Identifiers.confirmCancel].tap()
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the confirm sheet did not close")
    XCTAssertTrue(app.element(Identifiers.scanViewfinder).waitForExistence(timeout: 5), "Cancel did not return to scanning")
    XCTAssertFalse(app.element(Identifiers.overviewRoot).exists, "a server was saved")
    XCTAssertFalse(app.tabBars.firstMatch.exists, "the shell is shown, so a server was saved")
  }

  // MARK: Manual entry

  /// `localhost` is refused as a loopback address.
  @MainActor
  func testManualLocalhostIsRefusedAsLoopback() async throws {
    try await expectManualRejection("localhost", id: "address.loopback",
                                    cause: "That address points at this iPhone, not at a Pulse server.")
  }

  /// A plain-HTTP base address is refused.
  @MainActor
  func testManualHTTPAddressIsRefusedAsNotHTTPS() async throws {
    try await expectManualRejection("http://pulse.example.com", id: "address.notHTTPS",
                                    cause: "The address doesn't use HTTPS.")
  }

  /// The debug mock's own address is refused like any plain-HTTP address, and the mock hears nothing.
  @MainActor
  func testManualMockAddressIsRefusedAsNotHTTPS() async throws {
    let harness = try await MockHarness.start(self)
    try await expectManualRejection(harness.primary.baseURL.absoluteString, id: "address.notHTTPS",
                                    cause: "The address doesn't use HTTPS.")
    let requests = try await harness.primary.recordedRequests()
    XCTAssertTrue(requests.isEmpty, "a refused address reached the mock: \(requests.map(\.target))")
  }

  /// A connect link typed in manual entry is rejected with the connect-link message.
  @MainActor
  func testManualConnectLinkWithHTTPAddressIsRejected() async throws {
    try await expectManualRejection("pulse://connect?v=1&url=http%3A%2F%2Fpulse.example.com", id: "link.notHTTPS",
                                    cause: "The server address in this connect code doesn't use HTTPS.")
  }

  /// A connect link of a version this app does not read is rejected.
  @MainActor
  func testManualConnectLinkWithUnsupportedVersionIsRejected() async throws {
    try await expectManualRejection("pulse://connect?v=2&url=https%3A%2F%2Fpulse.example.com",
                                    id: "link.unsupportedVersion",
                                    cause: "This connect code uses a format this version of Pulse doesn't support.")
  }

  // MARK: External delivery

  /// An external connect link to a plain-HTTP server raises the rejection alert; nothing is saved.
  @MainActor
  func testExternalConnectLinkWithHTTPAddressIsRejected() throws {
    try expectExternalRejection("pulse://connect?v=1&url=http%3A%2F%2Fpulse.example.com", id: "link.notHTTPS",
                                cause: "The server address in this connect code doesn't use HTTPS.")
  }

  /// An external connect link without a server address raises the rejection alert; nothing is saved.
  @MainActor
  func testExternalConnectLinkWithoutAddressIsRejected() throws {
    try expectExternalRejection("pulse://connect?v=1", id: "link.missingURL",
                                cause: "This connect code doesn't include a server address.")
  }

  /// An external connect link of an unsupported version raises the rejection alert; nothing is saved.
  @MainActor
  func testExternalConnectLinkWithUnsupportedVersionIsRejected() throws {
    try expectExternalRejection("pulse://connect?v=2&url=https%3A%2F%2Fpulse.example.com",
                                id: "link.unsupportedVersion",
                                cause: "This connect code uses a format this version of Pulse doesn't support.")
  }

  // MARK: Steps

  /// Types `input` in manual entry, expects the `rejection.<id>` message naming `cause`, and checks the text is kept
  /// for correction and no server was saved.
  @MainActor
  private func expectManualRejection(_ input: String, id: String, cause: String,
                                     file: StaticString = #filePath, line: UInt = #line) async throws {
    let app = launchOnboarding(file: file, line: line)
    app.buttons[Identifiers.onboardingEnterAddress].tap()
    let field = app.textFields[Identifiers.manualEntryField]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "manual entry has no address field", file: file, line: line)
    field.tap()
    field.typeText(input)
    app.buttons[Identifiers.manualEntryContinue].tap()

    let message = app.descendants(matching: .any)[Identifiers.rejection(id)]
    XCTAssertTrue(message.waitForExistence(timeout: 5), "no '\(id)' rejection for \(input)", file: file, line: line)
    XCTAssertTrue(message.label.contains(cause), "rejection '\(message.label)' lacks '\(cause)'",
                  file: file, line: line)
    XCTAssertEqual(field.value as? String, input, "the entry was not kept for correction", file: file, line: line)
    XCTAssertFalse(app.descendants(matching: .any)[Identifiers.confirmSheet].exists,
                   "a refused entry went on to confirmation", file: file, line: line)
    XCTAssertFalse(app.descendants(matching: .any)[Identifiers.overviewRoot].exists, "a server was saved",
                   file: file, line: line)
  }

  /// Opens `link` from outside the app, expects the rejection alert naming `cause` (the text of the `id` message;
  /// a system alert does not expose the identifiers the app sets on its contents), dismisses it and checks that
  /// onboarding remains with no server saved.
  @MainActor
  private func expectExternalRejection(_ link: String, id _: String, cause: String,
                                       file: StaticString = #filePath, line: UInt = #line) throws {
    let app = launchOnboarding(file: file, line: line)
    app.open(try XCTUnwrap(URL(string: link), file: file, line: line))

    let alert = app.alerts.firstMatch
    XCTAssertTrue(alert.waitForExistence(timeout: 10), "no rejection alert for \(link)", file: file, line: line)
    let texts = alert.staticTexts.allElementsBoundByIndex.map(\.label) + [alert.label]
    XCTAssertTrue(texts.contains { $0.contains(cause) }, "alert \(texts) lacks '\(cause)'", file: file, line: line)
    XCTAssertFalse(app.descendants(matching: .any)[Identifiers.confirmSheet].exists,
                   "a rejected link went on to confirmation", file: file, line: line)

    alert.buttons.firstMatch.tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "the rejection alert did not close", file: file, line: line)
    XCTAssertTrue(app.descendants(matching: .any)[Identifiers.onboardingRoot].waitForExistence(timeout: 5),
                  "onboarding is gone after a rejected link", file: file, line: line)
    XCTAssertFalse(app.descendants(matching: .any)[Identifiers.overviewRoot].exists, "a server was saved",
                   file: file, line: line)
  }

  @MainActor
  private func launchOnboarding(file: StaticString, line: UInt) -> XCUIApplication {
    let app = AppLauncher.launch()
    XCTAssertTrue(app.descendants(matching: .any)[Identifiers.onboardingRoot].waitForExistence(timeout: 10),
                  "onboarding is not shown with no saved servers", file: file, line: line)
    return app
  }
}
