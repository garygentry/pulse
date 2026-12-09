import XCTest
import PulseKit
import PulseMock

/// The Notifications screenshot states: every Settings › Notifications status, the Time Sensitive note, the warning
/// row and the turn-off dialog; the pairing confirmations, the display-name problem, the permission guidance and
/// every pairing result; the removed and old-server notices; both payload-only labels; the push-server marker on the
/// Settings server row; and the Diagnostics notifications group. Each is one launch, reached through
/// `NotificationsScreens` (seeded statuses, mock scenarios, the Debug pair link and the debug-notify injector), and
/// attached through `capture(_:_:)` with a stable name. Like the rest of the class, it runs only in the Screenshots
/// plan and never compares pixels.
extension ScreenshotTests {
  // MARK: Settings › Notifications

  @MainActor func testNotificationsOff() async throws { try await shootNotifications(.off, "notifications-off") }

  @MainActor func testNotificationsNeedsPermission() async throws {
    try await shootNotifications(.needsPermission, "notifications-needs-permission")
  }

  /// Setting up lasts only while the first registration is in flight, which the client ends at its 10 s write
  /// timeout. A short start delay lets Settings › Notifications be on screen before that registration starts, so the
  /// status is shown whatever the launch time.
  @MainActor func testNotificationsSettingUp() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    try await harness.select(scenario: "timeout", for: .deviceRegister)
    let size = configuration().contentSize
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.contentSize = size
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.seedPushStatus = "settingUp"
      config.delayNotificationsStartMs = 8000
    }
    try NotificationsScreens.settingsNotifications(app)
    NotificationsScreens.expectStatus(app, "settingUp", timeout: 20)
    capture(app, "notifications-setting-up")
  }

  @MainActor func testNotificationsOn() async throws { try await shootNotifications(.on, "notifications-on") }

  @MainActor func testNotificationsPendingSync() async throws {
    try await shootNotifications(.preferencesPendingSync, "notifications-pending-sync")
  }

  @MainActor func testNotificationsRefreshOverdue() async throws {
    try await shootNotifications(.refreshOverdue, "notifications-refresh-overdue")
  }

  @MainActor func testNotificationsUnavailable() async throws {
    try await shootNotifications(.unavailableOnServer, "notifications-unavailable") { app, _ in
      XCTAssertFalse(app.element(Identifiers.notificationsPrefsHeader).exists,
                     "the preferences show although push is unavailable")
    }
  }

  @MainActor func testNotificationsRemoved() async throws {
    try await shootNotifications(.removedByServer, "notifications-removed") { app, _ in
      MonitoringUI.reveal(app, Identifiers.notificationsRemovedDismiss)
    }
  }

  @MainActor func testNotificationsRegistrationFailed() async throws {
    try await shootNotifications(.registrationFailed, "notifications-registration-failed")
  }

  @MainActor func testNotificationsTimeSensitiveNote() async throws {
    try await shootNotifications(.timeSensitiveNote, "notifications-time-sensitive-note") { app, _ in
      MonitoringUI.reveal(app, Identifiers.notificationsTimeSensitiveNote)
    }
  }

  @MainActor func testNotificationsWarning() async throws {
    try await shootNotifications(.warning, "notifications-warning")
  }

  @MainActor func testNotificationsTurnOffDialog() async throws {
    try await shootNotifications(.on, "notifications-turn-off-dialog") { app, _ in
      MonitoringUI.reveal(app, Identifiers.notificationsTurnOff).tap()
      let confirm = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                     Identifiers.notificationsTurnOffConfirm, "Turn Off")).firstMatch
      XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the turn-off dialog did not open")
    }
  }

  // MARK: Pairing confirmations and guidance

  @MainActor func testPairingEnable() async throws { try await shootSheet(.enable, "pairing-enable") }

  /// The enable confirmation with the name cleared and Confirm tapped: the problem shows and nothing is sent.
  @MainActor func testPairingEnableInvalidName() async throws {
    try await shootSheet(.enable, "pairing-enable-invalid-name") { app, _ in
      let field = app.textFields[Identifiers.pairingDisplayNameField]
      XCTAssertTrue(field.waitForExistence(timeout: 5), "no display-name field")
      field.tap()
      let length = (field.value as? String)?.count ?? 0
      field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: length + 4))
      let confirm = app.buttons[Identifiers.pairingConfirm]
      if confirm.isHittable { confirm.tap() } else { field.typeText("\n") }
      XCTAssertTrue(app.element(Identifiers.pairingDisplayNameProblem).waitForExistence(timeout: 5),
                    "no display-name problem")
    }
  }

  @MainActor func testPairingMove() async throws { try await shootSheet(.move, "pairing-move") }

  @MainActor func testPairingRepair() async throws { try await shootSheet(.repair, "pairing-repair") }

  @MainActor func testPairingPermission() async throws {
    try await shootSheet(.permissionGuidance, "pairing-permission")
  }

  // MARK: Pairing results (one per result key)

  @MainActor func testPairingResultRedeemed() async throws { try await shootPairingResult(.redeemed) }
  @MainActor func testPairingResultRedeemedNotRegistered() async throws {
    try await shootPairingResult(.redeemedNotRegistered)
  }
  @MainActor func testPairingResultTokenRefused() async throws { try await shootPairingResult(.tokenRefused) }
  @MainActor func testPairingResultCapReached() async throws { try await shootPairingResult(.capReached) }
  @MainActor func testPairingResultRateLimited() async throws { try await shootPairingResult(.rateLimited) }
  @MainActor func testPairingResultPushUnavailable() async throws { try await shootPairingResult(.pushUnavailable) }
  @MainActor func testPairingResultNotSetUp() async throws { try await shootPairingResult(.notSetUp) }
  @MainActor func testPairingResultUnreachable() async throws { try await shootPairingResult(.unreachable) }
  @MainActor func testPairingResultTimedOut() async throws { try await shootPairingResult(.timedOut) }
  @MainActor func testPairingResultServerError() async throws { try await shootPairingResult(.serverError) }
  @MainActor func testPairingResultStorageFailed() async throws { try await shootPairingResult(.storageFailed) }
  @MainActor func testPairingResultServerRemoved() async throws { try await shootPairingResult(.serverRemoved) }
  @MainActor func testPairingResultNotReady() async throws { try await shootPairingResult(.notReady) }

  @MainActor func testPairingResultOldServerWarning() async throws {
    try await shootSheet(.resultOldServerWarning, "pairing-result-old-server-warning")
  }

  // MARK: Notices

  /// The removed notice over the Overview after a refresh is answered 401.
  @MainActor func testNoticeRemoved() async throws {
    try await shootNotifications(.removedNotice, "notice-removed")
  }

  /// The old-server warning banner over the Overview after a move from an unreachable server.
  @MainActor func testNoticeOldServer() async throws {
    try await shootNotifications(.warning, "notice-old-server") { app, _ in
      try app.sectionTab("overview").tap()
      XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 5), "the Overview is not shown")
      XCTAssertTrue(app.element(Identifiers.noticeBanner(tone: "warn")).waitForExistence(timeout: 5),
                    "the warning banner is not shown over the Overview")
    }
  }

  // MARK: Payload-only

  @MainActor func testPayloadOnlyUnreachable() async throws {
    try await shootSheet(.payloadOnlyUnreachable, "payload-only-unreachable") { app, _ in
      MonitoringUI.reveal(app, Identifiers.payloadOnlyHandoff)
    }
  }

  @MainActor func testPayloadOnlyNoLongerConnected() async throws {
    try await shootSheet(.payloadOnlyNoLongerConnected, "payload-only-no-longer-connected")
  }

  // MARK: Settings server marker and Diagnostics

  /// Two saved servers, push on for the first: only its Settings row carries the push-server marker.
  @MainActor func testSettingsServersPushMarker() async throws {
    let harness = try await MockHarness.start(self, count: 2, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let size = configuration().contentSize
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.contentSize = size
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.seedPushStatus = "on"
    }
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")
    let marker = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@", Identifiers.settingsServerAccessoryPrefix)).firstMatch
    MonitoringUI.reveal(app, marker, named: "push-server marker")
    capture(app, "settings-servers-push-marker")
  }

  @MainActor func testDiagnosticsNotifications() async throws {
    try await shootNotifications(.diagnostics, "diagnostics-notifications")
  }

  // MARK: Steps

  /// The pairing result keys (`pairing.result.<key>`), each captured as `pairing-result-<key>`.
  enum PairingResultKey: String, CaseIterable {
    case redeemed, redeemedNotRegistered, tokenRefused, capReached, rateLimited, pushUnavailable, notSetUp
    case unreachable, timedOut, serverError, storageFailed, serverRemoved, notReady

    /// The sheet `NotificationsScreens` already reaches for this result, if any.
    var sheet: NotificationsScreens.Sheet? {
      switch self {
      case .redeemedNotRegistered: .resultNotRegistered
      case .timedOut: .resultTimedOut
      case .serverRemoved: .resultServerRemoved
      case .notReady: .resultNotReady
      default: nil
      }
    }

    /// The mock's redeem scenario that gives this result, for results reached from the enable confirmation.
    var redeemScenario: String? {
      switch self {
      case .tokenRefused: "pairing-refused"
      case .capReached: "device-cap-reached"
      case .rateLimited: "rate-limited"
      case .pushUnavailable: "push-unavailable"
      case .notSetUp: "push-not-configured"
      case .serverError: "server-error"
      default: nil
      }
    }
  }

  /// Launches `state` at the run's text size, runs `then` and captures `name`.
  @MainActor
  private func shootNotifications(_ state: NotificationsScreens.State, _ name: String,
                                  then: (XCUIApplication, MockHarness) async throws -> Void = { _, _ in })
    async throws {
    let (app, harness) = try await NotificationsScreens.open(state, in: self, contentSize: configuration().contentSize)
    try await then(app, harness)
    capture(app, name)
  }

  /// Opens `sheet` at the run's text size, runs `then` and captures `name`.
  @MainActor
  private func shootSheet(_ sheet: NotificationsScreens.Sheet, _ name: String,
                          then: (XCUIApplication, MockHarness) async throws -> Void = { _, _ in }) async throws {
    executionTimeAllowance = 240
    let (app, harness) = try await NotificationsScreens.open(sheet, in: self, contentSize: configuration().contentSize)
    try await then(app, harness)
    capture(app, name)
  }

  /// Brings up the pairing result `key` and captures `pairing-result-<key>`. Results with a `NotificationsScreens`
  /// sheet use it; the others start from the enable confirmation with the matching redeem scenario (or, for
  /// `unreachable`, the mock stopped listening before Confirm).
  @MainActor
  private func shootPairingResult(_ key: PairingResultKey) async throws {
    let name = "pairing-result-\(key.rawValue)"
    if let sheet = key.sheet { return try await shootSheet(sheet, name) }
    if key == .storageFailed {
      // A Keychain write failure cannot be caused from a UI test (no mock or Debug lever reaches the store).
      throw XCTSkip("\(name): a Keychain write failure cannot be produced in a UI test; reviewed from unit tests")
    }
    executionTimeAllowance = 240
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    if let scenario = key.redeemScenario { try await harness.select(scenario: scenario, for: .pairingRedeem) }
    let size = configuration().contentSize
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.contentSize = size
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.seedPushStatus = "off"
    }
    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: harness.primary, in: harness))
    XCTAssertTrue(app.element(Identifiers.pairingEnable).waitForExistence(timeout: 15), "no enable confirmation")
    if key == .unreachable { try await harness.primary.apply(.unreachable) }
    let confirm = app.buttons[Identifiers.pairingConfirm]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the confirmation has no Confirm")
    confirm.tap()
    XCTAssertTrue(app.element(Identifiers.pairingResult(key.rawValue)).waitForExistence(timeout: 30),
                  "pairing.result.\(key.rawValue) is not shown")
    if size != .ax5 {
      NotificationsScreens.expandToLargeDetent(app, sheet: app.element(Identifiers.pairingSheet),
                                               file: #filePath, line: #line)
    }
    capture(app, name)
  }
}
