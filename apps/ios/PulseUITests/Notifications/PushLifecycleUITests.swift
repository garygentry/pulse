import XCTest
import PulseKit
import PulseMock

/// The push lifecycle after pairing: turning off, revocation found on refresh, the server capability lost
/// and regained, preferences waiting for sync, server removal and the background refresh. Every case starts a
/// push-capable mock and launches seeded on with the stub APNs token and granted permission.
final class PushLifecycleUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
    // Notification Center and the icon badge persist across tests and launches.
    await MainActor.run { NotificationsUI.clearDelivered(XCUIApplication()) }
  }

  // MARK: Turn off

  /// Turn off in Settings › Notifications asks first; confirming unregisters (DELETE, 204), shows Off and clears the
  /// icon badge.
  @MainActor
  func testTurnOff() async throws {
    let (harness, app) = try await launchSeeded()
    try openNotifications(app)
    harness.clearRecordedRequests()

    MonitoringUI.reveal(app, Identifiers.notificationsTurnOff).tap()
    tapDialogButton(app, identifier: Identifiers.notificationsTurnOffConfirm, label: "Turn Off")

    let delete = try await harness.waitForPush(.deviceRemove, timeout: 10)
    XCTAssertEqual(delete?.status, 204, "no DELETE answered 204")
    expectStatus(app, key: "off", label: "Off")
    XCTAssertFalse(app.element(Identifiers.notificationsTurnOff).exists, "Turn off is still offered")

    XCTAssertNil(NotificationsUI.iconBadge(), "the icon badge is not cleared after turning off")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
  }

  // MARK: Revoked on refresh

  /// A refresh answered 401 ends push: the danger notice appears and the status reads removed by the server.
  /// Dismissing the notice removes it for good.
  ///
  /// The seed `on` is fresh, so an activation would not refresh it. The case seeds `refreshOverdue` and lets the
  /// launch refresh fail with a server error, so the next activation retries the registration. The revoke switch is
  /// on for that retry.
  @MainActor
  func testRevokedOnRefresh() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    try await harness.select(scenario: "server-error", for: .deviceRegister)
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "refreshOverdue"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    let failed = try await harness.waitForPush(.deviceRegister, status: 500, timeout: 15)
    XCTAssertNotNil(failed, "the launch refresh did not reach the mock")

    try await harness.setDeviceRevoked(true)
    harness.clearRecordedRequests()
    backgroundAndActivate(app)
    let revoked = try await harness.waitForPush(.deviceRegister, status: 401, timeout: 15)
    XCTAssertNotNil(revoked, "the activation did not retry the registration")

    let notice = app.element(Identifiers.noticeBanner(tone: "danger"))
    XCTAssertTrue(notice.waitForExistence(timeout: 10), "no danger notice after the 401")
    try openNotifications(app)
    expectStatus(app, key: "removedByServer", label: "Removed by the server")

    let dismiss = app.buttons[Identifiers.noticeDismiss]
    XCTAssertTrue(dismiss.waitForExistence(timeout: 5), "the notice has no Dismiss")
    dismiss.tap()
    XCTAssertTrue(notice.waitForNonExistence(timeout: 5), "Dismiss did not remove the notice")

    backgroundAndActivate(app)
    XCTAssertTrue(app.element(Identifiers.notificationsHeader).waitForExistence(timeout: 10))
    XCTAssertFalse(notice.waitForExistence(timeout: 3), "the dismissed notice came back after activation")
  }

  // MARK: Capability lost and returned

  /// The capability disappearing from a handshake suspends push (Unavailable, preferences hidden); its return in a
  /// newer handshake sends exactly one PUT and never re-pairs. The re-handshake trigger is scene activation: the
  /// store handshakes again when it comes back from the background.
  @MainActor
  func testCapabilityLostAndRegained() async throws {
    let (harness, app) = try await launchSeeded()
    try openNotifications(app)
    expectStatus(app, key: "on", label: "On for")
    XCTAssertTrue(app.element(Identifiers.notificationsPrefsHeader).waitForExistence(timeout: 5))

    try await harness.setPushCapability(false)
    backgroundAndActivate(app)
    expectStatus(app, key: "unavailableOnServer", label: "Unavailable on this server", timeout: 20)
    XCTAssertTrue(app.element(Identifiers.notificationsPrefsHeader).waitForNonExistence(timeout: 5),
                  "preferences are still shown while the capability is gone")

    harness.clearRecordedRequests()
    try await harness.setPushCapability(true)
    backgroundAndActivate(app)
    expectStatus(app, key: "on", label: "On for", timeout: 20)
    let put = try await harness.waitForPush(.deviceRegister, status: 200, timeout: 10)
    XCTAssertNotNil(put, "no PUT after the capability returned")
    XCTAssertTrue(app.element(Identifiers.notificationsPrefsHeader).waitForExistence(timeout: 5))

    let requests = try await harness.primary.recordedRequests()
    XCTAssertEqual(requests.filter { $0.operation == .deviceRegister }.count, 1,
                   "expected exactly one PUT after the capability returned")
    XCTAssertTrue(requests.filter { $0.operation == .pairingRedeem }.isEmpty, "the return re-paired")
  }

  // MARK: Pending preference change

  /// A preference change whose PUT never completes shows the pending row; once the server answers again, the next
  /// activation retries and the row goes away.
  @MainActor
  func testPreferencesPendingSync() async throws {
    let (harness, app) = try await launchSeeded()
    try await harness.select(scenario: "timeout", for: .deviceRegister)
    try openNotifications(app)

    let info = MonitoringUI.reveal(app, Identifiers.notificationsPref("info"))
    let toggle = info.switches.firstMatch.exists ? info.switches.firstMatch : info
    toggle.tap()
    let pending = MonitoringUI.reveal(app, Identifiers.notificationsPrefPending)
    XCTAssertTrue(pending.exists, "no pending row after toggling Info")
    let held = try await harness.waitForPush(.deviceRegister, timeout: 10)
    XCTAssertNotNil(held, "the preference change sent no PUT")

    try await harness.select(scenario: "registered", for: .deviceRegister)
    // The held PUT ends with the client's write timeout; an activation while it is still in flight is skipped, so
    // activate again until the retry confirms the preferences.
    var cleared = false
    for _ in 0..<6 where !cleared {
      backgroundAndActivate(app)
      cleared = app.element(Identifiers.notificationsPrefPending).waitForNonExistence(timeout: 6)
    }
    XCTAssertTrue(cleared, "the pending row stayed after the server answered again")
    let ok = try await harness.waitForPush(.deviceRegister, status: 200, timeout: 5)
    XCTAssertNotNil(ok, "no successful PUT confirmed the preferences")
  }

  // MARK: Remove the push server

  /// Removing the push server unregisters it (DELETE within 5 s of confirming), withdraws its delivered
  /// notifications and clears the icon badge.
  @MainActor
  func testServerRemoval() async throws {
    let (harness, app) = try await launchSeeded { config in
      config.injectNotifications = ["firing-critical"]
    }
    NotificationsUI.allowIfPrompted(timeout: 2)
    let title = NotificationsUI.firingCriticalTitle
    // The launch injection's banner may already be gone by the time the app is live; let a showing one go away
    // before opening Notification Center.
    let banner = NotificationsUI.banner(titled: title)
    XCTAssertTrue(banner.waitForNonExistence(timeout: 20), "the banner did not go away")
    XCTAssertEqual(NotificationsUI.notificationCount(titled: title), 1, "the notification is not delivered")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

    try app.sectionTab("settings").tap()
    let port = harness.primary.baseURL.mockPort
    let row = app.serverRows(port: port).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 10), "no row for the push server")
    row.swipeLeft()
    let remove = app.buttons.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ OR label == %@", "settings.server.remove.", "Remove")).firstMatch
    XCTAssertTrue(remove.waitForExistence(timeout: 5), "the row has no Remove swipe action")
    remove.tap()
    harness.clearRecordedRequests()
    tapDialogButton(app, identifier: Identifiers.settingsRemoveConfirm, label: "Remove server")
    let confirmed = ContinuousClock.now

    let delete = try await harness.waitForPush(.deviceRemove, timeout: 5)
    XCTAssertNotNil(delete, "no DELETE within 5 s of confirming the removal")
    XCTAssertLessThan(ContinuousClock.now - confirmed, .seconds(5))
    XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 15),
                  "removing the only server did not return to onboarding")

    XCTAssertEqual(NotificationsUI.notificationCount(titled: title), 0,
                   "Notification Center still lists \(title) after the removal")
    XCTAssertNil(NotificationsUI.iconBadge(), "the icon badge is not cleared after the removal")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
  }

  // MARK: Background refresh

  /// The background refresh handler, run once at launch, sends exactly one PUT and Diagnostics shows when it ran.
  @MainActor
  func testBackgroundRefresh() async throws {
    let (harness, app) = try await launchSeeded { config in config.backgroundRefreshNow = true }
    let put = try await harness.waitForPush(.deviceRegister, status: 200, timeout: 15)
    XCTAssertNotNil(put, "the background refresh sent no PUT")

    try app.sectionTab("settings").tap()
    let row = app.element(Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row")
    row.tap()
    let last = MonitoringUI.reveal(app, Identifiers.diagnosticsNotifications("lastBackground"))
    MonitoringUI.expectMatch(last, NSPredicate(format: "NOT (label CONTAINS %@)", "Never"))

    let puts = try await harness.primary.recordedRequests().filter { $0.operation == .deviceRegister }
    XCTAssertEqual(puts.count, 1, "expected exactly one PUT from the background refresh")
  }

  // MARK: Helpers

  /// Starts a push-capable mock and launches seeded on with the stub token and granted permission.
  @MainActor
  private func launchSeeded(file: StaticString = #filePath, line: UInt = #line,
                            _ configure: (inout LaunchConfiguration) -> Void = { _ in })
    async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      configure(&config)
    }, file: file, line: line)
    return (harness, app)
  }

  /// Shows Settings and scrolls to the Notifications section.
  @MainActor
  private func openNotifications(_ app: XCUIApplication, file: StaticString = #filePath,
                                 line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    MonitoringUI.reveal(app, Identifiers.notificationsHeader, file: file, line: line)
  }

  /// Waits for the Settings status to be `key`: the label's own identifier, or the combined status group (which
  /// carries `notifications.status`) reading `label` first.
  @MainActor
  private func expectStatus(_ app: XCUIApplication, key: String, label: String, timeout: TimeInterval = 10,
                            file: StaticString = #filePath, line: UInt = #line) {
    let status = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier == %@ OR (identifier == %@ AND label BEGINSWITH %@)",
      Identifiers.notificationsStatus(key), Identifiers.notificationsStatus, label)).firstMatch
    XCTAssertTrue(status.waitForExistence(timeout: timeout),
                  "the status is not \(key): \(app.element(Identifiers.notificationsStatus).label)",
                  file: file, line: line)
  }

  /// Sends the app Home, waits until it leaves the foreground, and activates it again.
  @MainActor
  private func backgroundAndActivate(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCUIDevice.shared.press(.home)
    let deadline = Date.now.addingTimeInterval(10)
    while app.state == .runningForeground && Date.now < deadline {
      _ = app.wait(for: .runningBackground, timeout: 0.5)
    }
    XCTAssertNotEqual(app.state, .runningForeground, "the app did not leave the foreground", file: file, line: line)
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app did not return to the foreground",
                  file: file, line: line)
  }

  /// Taps a confirmation-dialog button, matched by identifier or by label (system dialogs may drop identifiers).
  @MainActor
  private func tapDialogButton(_ app: XCUIApplication, identifier: String, label: String,
                               file: StaticString = #filePath, line: UInt = #line) {
    let button = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, label))
      .firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5), "the dialog has no '\(label)'", file: file, line: line)
    button.tap()
    XCTAssertTrue(button.waitForNonExistence(timeout: 5), "the dialog did not close", file: file, line: line)
  }
}
