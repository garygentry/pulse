import XCTest
import PulseMock

/// Runs against the Release `Pulse.app` with a live in-process mock. If any debug mechanism were compiled in, the app
/// could reach the mock, so "the mock saw nothing" is a meaningful negative result.
///
/// Precondition: the simulator Keychain is reset before the plan runs (the verify script does this), because Release
/// ignores the reset argument and a saved server would hide onboarding.
final class DebugArgumentsInertTests: XCTestCase {
  /// Accessibility identifiers and the one English string these tests query, copied from the app modules.
  private enum ID {
    /// Onboarding, `OnboardingRoot.swift`.
    static let onboardingRoot = "onboarding.root"
    /// Onboarding, `AddServerFlow.swift`: the "Enter address" button.
    static let enterAddress = "onboarding.enterAddress"
    /// Onboarding, `ManualEntryView.swift`.
    static let manualEntryField = "manualEntry.field"
    static let manualEntryContinue = "manualEntry.continue"
    /// Onboarding, `ScanView.swift`: `rejection.<message id>`.
    static let rejectionNotHTTPS = "rejection.address.notHTTPS"
    static let rejectionLoopback = "rejection.address.loopback"
    /// Onboarding, `ConfirmServerSheet.swift`.
    static let confirmSheet = "confirm.sheet"
    /// AppShell catalog `connection.certificate` (English).
    static let certificateStateText = "Certificate not trusted"
  }

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Every debug launch argument is inert in Release.
  @MainActor
  func testDebugArgumentsAreInert() async throws {
    let mock = try await MockServer.start()
    addTeardownBlock { await mock.stop() }
    let app = XCUIApplication()
    app.launchArguments = [
      "-PulseResetState",
      "-PulseDebugMockServer", mock.baseURL.absoluteString,
      "-PulseDebugStateOverride", "certificateNotTrusted",
      "-PulseStubScanner", "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com",
      "-PulseStubCameraPermission", "authorized",
      "-PulseDebugTimelinePausedOffset", "90000",
    ]
    app.launch()

    // 1. Onboarding is shown.
    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].waitForExistence(timeout: 10),
                  "onboarding is not shown: a debug argument may have added a server")
    // 2. No saved server, so no tab shell.
    XCTAssertEqual(app.tabBars.count, 0, "the tab shell is shown")
    // 3. No forced connection state.
    let forced = app.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", ID.certificateStateText))
    XCTAssertEqual(forced.count, 0, "the state override took effect")

    // 4. After a settle, the mock was never contacted.
    try await Task.sleep(for: .seconds(3))
    let requests = try await mock.recordedRequests()
    XCTAssertTrue(requests.isEmpty, "the Release app contacted the loopback mock: \(requests.map(\.target))")

    // 5. The stub scanner was not selected: no confirm sheet for its link.
    XCTAssertFalse(app.descendants(matching: .any)[ID.confirmSheet].exists, "the stub scanner delivered a link")
    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].exists)
  }

  /// The Release build refuses loopback and non-HTTPS addresses in manual entry.
  @MainActor
  func testManualEntryRefusesLoopbackAndHTTP() async throws {
    let mock = try await MockServer.start()
    addTeardownBlock { await mock.stop() }
    let port = try XCTUnwrap(mock.baseURL.port)
    let app = XCUIApplication()
    app.launch()

    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].waitForExistence(timeout: 10))
    let enter = app.buttons[ID.enterAddress]
    XCTAssertTrue(enter.waitForExistence(timeout: 5), "no Enter address button")
    enter.tap()

    let field = app.textFields[ID.manualEntryField]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "manual entry is not shown")

    // Plain HTTP to the live mock: refused as not HTTPS, and nothing is sent.
    let httpAddress = "http://127.0.0.1:\(port)"
    submit(httpAddress, in: field, app: app)
    XCTAssertTrue(app.descendants(matching: .any)[ID.rejectionNotHTTPS].waitForExistence(timeout: 5),
                  "no not-HTTPS rejection for \(httpAddress)")
    try await Task.sleep(for: .seconds(1))
    let requests = try await mock.recordedRequests()
    XCTAssertTrue(requests.isEmpty, "manual entry reached the loopback mock: \(requests.map(\.target))")

    // A bare loopback name: refused as loopback.
    clear(field, count: httpAddress.count)
    submit("localhost:8080", in: field, app: app)
    XCTAssertTrue(app.descendants(matching: .any)[ID.rejectionLoopback].waitForExistence(timeout: 5),
                  "no loopback rejection for localhost:8080")
    XCTAssertEqual(app.tabBars.count, 0, "a server was saved")
  }

  @MainActor
  private func submit(_ text: String, in field: XCUIElement, app: XCUIApplication) {
    field.tap()
    field.typeText(text)
    app.buttons[ID.manualEntryContinue].tap()
  }

  @MainActor
  private func clear(_ field: XCUIElement, count: Int) {
    field.tap()
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: count + 2))
  }
}
