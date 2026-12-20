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
    /// Notifications, `NotificationsSettingsSection.swift`: the section header.
    static let notificationsHeader = "notifications.header"
    /// The `aps.alert.title` of the `firing-critical` push-payload fixture.
    static let firingCriticalTitle = "ExampleHostDown"
    /// GlanceWidgetsUI, `WidgetGalleryView.swift`: the DEBUG widget gallery root.
    static let galleryRoot = "gallery.root"
  }

  /// Springboard, which draws banners, Notification Center and the permission alert.
  @MainActor private var springboard: XCUIApplication {
    XCUIApplication(bundleIdentifier: "com.apple.springboard")
  }
  /// The contract-directory variable the test plan sets for the runner; forwarded so a debug injector could find
  /// its fixtures if it were compiled in.
  private static let contractDirectoryKey = "PULSE_CONTRACT_DIR"

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Every debug launch argument is inert in Release.
  @MainActor
  func testDebugArgumentsAreInert() async throws {
    let mock = try await MockServer.start(configuration: .init(pushCapability: true))
    addTeardownBlock { await mock.stop() }
    // Notification Center persists across runs (and the Debug suites share the bundle id), so compare counts.
    let cellsBefore = notificationCenterCount(titled: ID.firingCriticalTitle)
    let app = XCUIApplication()
    forwardContractDirectory(to: app)
    app.launchArguments = [
      "-PulseResetState",
      "-PulseDebugMockServer", mock.baseURL.absoluteString,
      "-PulseDebugStateOverride", "certificateNotTrusted",
      "-PulseStubScanner", "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com",
      "-PulseStubCameraPermission", "authorized",
      "-PulseDebugTimelinePausedOffset", "90000",
      "-PulseStubAPNsToken", String(repeating: "0", count: 64),
      "-PulseStubNotificationPermission", "granted",
      "-PulseDebugInjectNotification", "firing-critical",
      "-PulseDebugBGRefreshNow",
      "-PulseDebugStickyArguments",
      "-PulseDebugSeedPushStatus", "on",
      "-PulseDebugDelayNotificationsStart", "2000",
      "-PulseDebugWrites", "denied:capability-false",
      "-PulseDebugInjectAction", "firing-critical", "PULSE_ACK",
      "-PulseDebugWidgetGallery",
      "-PulseDebugLiveActivityUpdate", "update-firing",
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

    // 3a. The DEBUG widget gallery did not replace the root.
    XCTAssertFalse(app.descendants(matching: .any)[ID.galleryRoot].exists, "the widget gallery is shown")

    // 4. After a settle, the mock was never contacted (no session, no /__mock/writes, no mutation route).
    try await Task.sleep(for: .seconds(3))
    let requests = try await mock.recordedRequests()
    XCTAssertTrue(requests.isEmpty, "the Release app contacted the loopback mock: \(requests.map(\.target))")

    // 5. The stub scanner was not selected: no confirm sheet for its link.
    XCTAssertFalse(app.descendants(matching: .any)[ID.confirmSheet].exists, "the stub scanner delivered a link")
    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].exists)

    // 6. Nothing was posted, nothing asked for permission, nothing registered for push, and no Notifications section.
    XCTAssertFalse(banner(titled: ID.firingCriticalTitle).exists, "a debug notification banner was shown")
    XCTAssertEqual(springboard.alerts.count, 0, "Springboard showed an alert: the Release app asked for permission")
    XCTAssertFalse(requests.contains { $0.target.hasPrefix("/api/push") },
                   "the Release app sent a push request")
    XCTAssertFalse(app.descendants(matching: .any)[ID.notificationsHeader].exists,
                   "a Notifications section is shown")
    XCTAssertLessThanOrEqual(notificationCenterCount(titled: ID.firingCriticalTitle), cellsBefore,
                             "a debug notification reached Notification Center")
  }

  /// The debug notify link is an ordinary (malformed) link in Release: it posts nothing and the app keeps running.
  @MainActor
  func testDebugNotifyLinkIsAnOrdinaryLinkInRelease() async throws {
    let mock = try await MockServer.start(configuration: .init(pushCapability: true))
    addTeardownBlock { await mock.stop() }
    let app = XCUIApplication()
    forwardContractDirectory(to: app)
    app.launch()
    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].waitForExistence(timeout: 10))

    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "pulse://debug/notify?scenario=firing-critical")))
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app is not in the foreground after the link")
    XCTAssertFalse(banner(titled: ID.firingCriticalTitle).waitForExistence(timeout: 5),
                   "the debug notify link posted a notification in Release")
    XCTAssertEqual(springboard.alerts.count, 0, "Springboard showed an alert: the Release app asked for permission")
    XCTAssertEqual(app.state, .runningForeground, "the app did not survive the link")
    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].exists, "onboarding is gone")
    let requests = try await mock.recordedRequests()
    XCTAssertTrue(requests.isEmpty, "the Release app contacted the loopback mock: \(requests.map(\.target))")
  }

  /// In Release `pulse://debug/pair` is an ordinary (unknown) link: it reaches no pairing flow, opens no pairing
  /// sheet, asks for no permission and sends nothing to the server.
  @MainActor
  func testDebugPairLinkIsAnOrdinaryLinkInRelease() async throws {
    let mock = try await MockServer.start(configuration: .init(pushCapability: true))
    addTeardownBlock { await mock.stop() }
    let app = XCUIApplication()
    forwardContractDirectory(to: app)
    app.launch()
    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].waitForExistence(timeout: 10))

    let token = String(repeating: "A", count: 22)
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "pulse://debug/pair?server=0&pair=\(token)")))
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app is not in the foreground after the link")
    XCTAssertFalse(app.descendants(matching: .any)["pairing.sheet"].waitForExistence(timeout: 5),
                   "the debug pair link opened the pairing sheet in Release")
    XCTAssertEqual(springboard.alerts.count, 0, "Springboard showed an alert: the Release app asked for permission")
    XCTAssertEqual(app.state, .runningForeground, "the app did not survive the link")
    XCTAssertTrue(app.descendants(matching: .any)[ID.onboardingRoot].exists, "onboarding is gone")
    let requests = try await mock.recordedRequests()
    XCTAssertTrue(requests.isEmpty, "the Release app contacted the loopback mock: \(requests.map(\.target))")
  }

  @MainActor
  private func forwardContractDirectory(to app: XCUIApplication) {
    if let directory = ProcessInfo.processInfo.environment[Self.contractDirectoryKey], !directory.isEmpty {
      app.launchEnvironment[Self.contractDirectoryKey] = directory
    }
  }

  /// A Springboard element (banner) whose label contains `title`.
  @MainActor
  private func banner(titled title: String) -> XCUIElement {
    springboard.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
  }

  /// Opens Notification Center, counts the elements whose label contains `title`, and closes it again.
  @MainActor
  private func notificationCenterCount(titled title: String) -> Int {
    let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.0))
    top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.6)))
    _ = springboard.otherElements.firstMatch.waitForExistence(timeout: 2)
    let count = springboard.descendants(matching: .any)
      .matching(NSPredicate(format: "label CONTAINS %@", title)).count
    let bottom = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99))
    bottom.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
    return count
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
