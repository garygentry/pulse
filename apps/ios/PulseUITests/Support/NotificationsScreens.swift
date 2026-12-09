import Foundation
import XCTest
import PulseKit
import PulseMock

/// Launches and navigation for the Settings-side notification states, shared by the accessibility audits and the
/// screenshots. Each state is one launch against push-capable mocks (unless the state needs the capability off),
/// seeded through `-PulseDebugSeedPushStatus` with the placeholder APNs token and granted permission unless stated.
/// Every wait is an element expectation, never a fixed sleep.
@MainActor
enum NotificationsScreens {
  /// A Settings-side notification state.
  enum State: String, CaseIterable {
    /// Paired (seeded `on`); Settings scrolled to the Notifications header.
    case on
    /// Push capability, no pairing; Settings scrolled to the Notifications header.
    case off
    /// Paired, with every alert setting off in iOS (`alertsOff`); the Settings tab carries the attention phrase.
    case needsPermission
    /// Seeded `settingUp` with the first registration held by the mock.
    case settingUp
    /// Seeded `preferencesPendingSync`, any refresh held so the pending state stays.
    case preferencesPendingSync
    /// Seeded `refreshOverdue`, the activation refresh failing with a server error so it stays overdue.
    case refreshOverdue
    /// Seeded `unavailableOnServer` against a mock without the push capability.
    case unavailableOnServer
    /// Seeded `removedByServer` (no pairing, the removed notice pending).
    case removedByServer
    /// Seeded `registrationFailed`, the retry failing with a server error.
    case registrationFailed
    /// A move away from an unreachable server: the old-server warning row in Settings.
    case warning
    /// A refresh answered 401 while foreground: the removed notice banner up (Overview).
    case removedNotice
    /// Paired; Settings › Diagnostics scrolled to the Notifications group.
    case diagnostics

    /// The status key (`NotificationStatus.identifierKey`) the Settings section shows, for the status states.
    var statusKey: String? {
      switch self {
      case .on, .warning: "on"
      case .off: "off"
      case .needsPermission, .settingUp, .preferencesPendingSync, .refreshOverdue, .unavailableOnServer,
           .removedByServer, .registrationFailed: rawValue
      case .removedNotice, .diagnostics: nil
      }
    }
  }

  /// The six seeded problem and transitional statuses audited in one loop.
  static let seededStatuses: [State] = [
    .preferencesPendingSync, .refreshOverdue, .unavailableOnServer, .removedByServer, .registrationFailed, .settingUp,
  ]

  /// The English label each status starts with (the combined status group reads it first).
  nonisolated static func statusLabel(_ key: String) -> String {
    switch key {
    case "on": "On"
    case "off": "Off"
    case "needsPermission": "Needs permission"
    case "settingUp": "Setting up"
    case "preferencesPendingSync": "Preferences pending sync"
    case "refreshOverdue": "Refresh overdue"
    case "unavailableOnServer": "Unavailable on this server"
    case "removedByServer": "Removed by the server"
    case "registrationFailed": "Registration failed"
    default: key
    }
  }

  /// The VoiceOver value of the Settings tab while a notification problem needs attention.
  nonisolated static let attentionPhrase = "Notifications need attention"

  /// How far down from the top of the screen the shell chrome reaches when expanded, measured by the last `open` on
  /// the Overview. The chrome scrolls with the list and leaves the hierarchy once collapsed, but the accessibility
  /// audit scrolls the list back up as it goes, so the audit needs this to know what the chrome can cover.
  private(set) static var chromeHeight: CGFloat?

  /// Launches `state` at `contentSize` for `testCase` and brings its screen to the front. Returns the app and the
  /// harness.
  static func open(_ state: State, in testCase: XCTestCase, contentSize: LaunchConfiguration.ContentSize,
                   file: StaticString = #filePath, line: UInt = #line) async throws -> (XCUIApplication, MockHarness) {
    let harness = try await MockHarness.start(
      testCase, count: state == .warning ? 2 : 1,
      configuration: .init(pushCapability: state != .unavailableOnServer))
    clearPushState(after: testCase, using: harness)
    switch state {
    case .settingUp, .preferencesPendingSync:
      try await harness.select(scenario: "timeout", for: .deviceRegister)
    case .refreshOverdue, .registrationFailed, .removedNotice:
      try await harness.select(scenario: "server-error", for: .deviceRegister)
    default:
      break
    }
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.contentSize = contentSize
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = state == .needsPermission ? "alertsOff" : "granted"
      switch state {
      case .off: config.seedPushStatus = "off"
      case .needsPermission, .warning, .diagnostics, .on: config.seedPushStatus = "on"
      case .removedNotice: config.seedPushStatus = "refreshOverdue"
      default: config.seedPushStatus = state.rawValue
      }
    }, file: file, line: line)
    // The launch waits for the live chrome, so it is on screen and fully expanded here.
    let chrome = app.descendants(matching: .any)[Identifiers.chromeServer].firstMatch
    chromeHeight = chrome.exists ? chrome.frame.maxY : nil

    switch state {
    case .warning:
      try await moveFromUnreachable(app, harness: harness, file: file, line: line)
      try settingsNotifications(app, file: file, line: line)
      MonitoringUI.reveal(app, warningRow(app), named: "warning row", file: file, line: line)
    case .removedNotice:
      try await revokeOnRefresh(app, harness: harness, file: file, line: line)
    case .diagnostics:
      try diagnosticsNotifications(app, file: file, line: line)
    case .needsPermission:
      expectSettingsAttention(app, file: file, line: line)
      try settingsNotifications(app, file: file, line: line)
      expectStatus(app, "needsPermission", file: file, line: line)
    default:
      try settingsNotifications(app, file: file, line: line)
      if let key = state.statusKey { expectStatus(app, key, file: file, line: line) }
    }
    return (app, harness)
  }

  // MARK: Clean-up

  /// The test case whose push state is already cleared at its end.
  private static var clearingTestCase: ObjectIdentifier?

  /// Clears the push state when `testCase` ends, pass or fail: the debug state reset leaves push records and pending
  /// notices in place, so a removed notice or old-server warning would otherwise show over every later test's
  /// screens. Relaunches seeded `off` against `harness`'s mock (the seed needs a server), which empties them.
  /// Registered once per test case; teardown blocks run last-registered first, so it runs before the harness stops.
  private static func clearPushState(after testCase: XCTestCase, using harness: MockHarness) {
    guard clearingTestCase != ObjectIdentifier(testCase) else { return }
    clearingTestCase = ObjectIdentifier(testCase)
    testCase.addTeardownBlock { @MainActor in
      let app = try await MonitoringUI.launchLive(harness, configure: { $0.seedPushStatus = "off" })
      app.terminate()
    }
  }

  // MARK: Navigation

  /// Shows Settings and scrolls to the Notifications section header.
  static func settingsNotifications(_ app: XCUIApplication, file: StaticString = #filePath,
                                    line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown",
                  file: file, line: line)
    MonitoringUI.reveal(app, Identifiers.notificationsHeader, file: file, line: line)
  }

  /// Shows Settings › Diagnostics and scrolls to the Notifications group.
  static func diagnosticsNotifications(_ app: XCUIApplication, file: StaticString = #filePath,
                                       line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    let row = app.element(Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row", file: file, line: line)
    row.tap()
    XCTAssertTrue(app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 5), "Diagnostics is not shown",
                  file: file, line: line)
    MonitoringUI.reveal(app, Identifiers.diagnosticsNotifications, file: file, line: line)
  }

  /// The first old-server warning row in Settings (`notifications.warning.<uuid>`, not its Dismiss).
  static func warningRow(_ app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND NOT (identifier ENDSWITH %@)",
      Identifiers.notificationsWarningPrefix, ".dismiss")).firstMatch
  }

  /// The Settings status for `key`: the label's own identifier, or the combined status group reading its label first.
  static func status(_ app: XCUIApplication, _ key: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier == %@ OR (identifier == %@ AND label BEGINSWITH %@)",
      Identifiers.notificationsStatus(key), Identifiers.notificationsStatus, statusLabel(key))).firstMatch
  }

  /// Waits for the Settings status to be `key`.
  static func expectStatus(_ app: XCUIApplication, _ key: String, timeout: TimeInterval = 15,
                           file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(status(app, key).waitForExistence(timeout: timeout),
                  "the status is not \(key): \(app.element(Identifiers.notificationsStatus).label)",
                  file: file, line: line)
  }

  /// Waits for the Settings tab's value to carry the attention phrase.
  static func expectSettingsAttention(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    guard let tab = try? app.sectionTab("settings", file: file, line: line) else { return }
    MonitoringUI.expectMatch(tab, NSPredicate(format: "value CONTAINS %@", attentionPhrase), timeout: 15,
                             file: file, line: line)
  }

  /// Sends the app Home, waits until it leaves the foreground, and activates it again.
  static func backgroundAndActivate(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCUIDevice.shared.press(.home)
    let deadline = Date.now.addingTimeInterval(10)
    while app.state == .runningForeground && Date.now < deadline {
      _ = app.wait(for: .runningBackground, timeout: 0.5)
    }
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app did not return to the foreground",
                  file: file, line: line)
  }

  // MARK: Flows

  /// Moves push from `mocks[0]` (made unreachable) to `mocks[1]` through the Debug pair link and closes the result.
  static func moveFromUnreachable(_ app: XCUIApplication, harness: MockHarness, file: StaticString = #filePath,
                                  line: UInt = #line) async throws {
    let (a, b) = (harness.mocks[0], harness.mocks[1])
    try await a.apply(.unreachable)
    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: b, in: harness), file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.pairingMove).waitForExistence(timeout: 15), "no move confirmation",
                  file: file, line: line)
    let confirm = app.buttons[Identifiers.pairingConfirm]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the confirmation has no Confirm", file: file, line: line)
    confirm.tap()
    XCTAssertTrue(app.element(Identifiers.pairingResultOldServer).waitForExistence(timeout: 30),
                  "the result has no old-server warning", file: file, line: line)
    let done = app.buttons[Identifiers.pairingResultDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the result has no Done", file: file, line: line)
    done.tap()
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForNonExistence(timeout: 10),
                  "the pairing sheet did not close", file: file, line: line)
    // The move also posts the warning as a banner over the Overview.
    XCTAssertTrue(app.element(Identifiers.noticeBanner(tone: "warn")).waitForExistence(timeout: 10),
                  "the move posted no warning banner", file: file, line: line)
  }

  /// With the launch refresh failed (seeded `refreshOverdue`, `server-error`), turns revocation on and activates the
  /// app again, so the retry is answered 401 and the removed notice shows over the Overview.
  static func revokeOnRefresh(_ app: XCUIApplication, harness: MockHarness, file: StaticString = #filePath,
                              line: UInt = #line) async throws {
    let failed = try await harness.waitForPush(.deviceRegister, status: 500, timeout: 15)
    XCTAssertNotNil(failed, "the launch refresh did not reach the mock", file: file, line: line)
    try await harness.setDeviceRevoked(true)
    harness.clearRecordedRequests()
    backgroundAndActivate(app, file: file, line: line)
    let revoked = try await harness.waitForPush(.deviceRegister, status: 401, timeout: 15)
    XCTAssertNotNil(revoked, "the activation did not retry the registration", file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.noticeBanner(tone: "danger")).waitForExistence(timeout: 10),
                  "no removed notice after the 401", file: file, line: line)
  }
}
