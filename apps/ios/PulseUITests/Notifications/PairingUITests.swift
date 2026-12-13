import XCTest
import PulseKit
import PulseMock

/// Pairing: enabling push from a pair link, the permission and capability refusals, re-pairing, moving
/// push between servers (with the old server reachable or not), the display-name check, every redeem refusal, and a
/// second link while the sheet is up.
///
/// A connect link cannot name the loopback, plain-HTTP mock, so the pairing sheet is opened with the Debug pair link
/// (`NotificationsUI.pairLink(for:in:)`), delivered through the system. Requests are asserted only through the mock's
/// redacted request records.
final class PairingUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  // MARK: Enable from a pair link

  /// Enabling push names the server, asks iOS (the real prompt) when it has not been answered, redeems, registers
  /// and shows On in Settings. The mock records one unauthenticated redeem (201) and one PUT.
  @MainActor
  func testEnable() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
    }
    harness.clearRecordedRequests()
    try openPairing(app, harness: harness, mock: harness.primary)

    let enable = app.element(Identifiers.pairingEnable)
    XCTAssertTrue(enable.waitForExistence(timeout: 15), "no enable confirmation")
    expectTitle(app, contains: serverName(harness.primary))
    confirm(app)
    NotificationsUI.allowIfPrompted(timeout: 3)   // already answered on a reused simulator: returns false

    // The working step lasts while the redeem and the first registration run.
    let working = app.element(Identifiers.pairingWorking)
    let redeemed = app.element(Identifiers.pairingResult("redeemed"))
    XCTAssertTrue(working.waitForExistence(timeout: 5) || redeemed.exists, "the working step never showed")
    XCTAssertTrue(redeemed.waitForExistence(timeout: 20),
                  "no redeemed result: \(resultKeys(app))")
    finishResult(app)

    try openNotifications(app)
    expectStatus(app, key: "on", label: "On for")

    let redeem = try await harness.waitForPush(.pairingRedeem, status: 201, timeout: 5)
    let put = try await harness.waitForPush(.deviceRegister, status: 200, timeout: 5)
    XCTAssertEqual(redeem?.authorization.count, 0, "the redeem carried an Authorization header")
    XCTAssertNotNil(put, "no PUT after the redeem")
    let requests = try await harness.primary.recordedRequests()
    XCTAssertEqual(requests.filter { $0.operation == .pairingRedeem }.count, 1, "expected exactly one redeem")
    XCTAssertEqual(requests.filter { $0.operation == .deviceRegister }.count, 1, "expected exactly one PUT")
  }

  // MARK: Permission denied

  /// Permission denied shows the guidance with Open iOS Settings and never redeems.
  @MainActor
  func testPermissionDenied() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "denied"
    }
    harness.clearRecordedRequests()
    try openPairing(app, harness: harness, mock: harness.primary)
    XCTAssertTrue(app.element(Identifiers.pairingEnable).waitForExistence(timeout: 15), "no enable confirmation")
    confirm(app)

    XCTAssertTrue(app.element(Identifiers.pairingPermission).waitForExistence(timeout: 10), "no permission guidance")
    XCTAssertTrue(app.element(Identifiers.pairingPermissionOpenSettings).waitForExistence(timeout: 5),
                  "the guidance has no Open iOS Settings")
    let redeem = try await harness.waitForPush(.pairingRedeem, timeout: 3)
    XCTAssertNil(redeem, "a redeem was sent although permission is denied")
    let done = app.buttons[Identifiers.pairingPermissionDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5))
    done.tap()
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForNonExistence(timeout: 10))
  }

  // MARK: Server without push

  /// A server without the push capability shows the not-set-up result before any prompt or redeem, and Settings
  /// shows no Notifications section.
  @MainActor
  func testNoCapability() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
    }
    harness.clearRecordedRequests()
    try openPairing(app, harness: harness, mock: harness.primary)

    XCTAssertTrue(app.element(Identifiers.pairingResult("notSetUp")).waitForExistence(timeout: 15),
                  "no not-set-up result: \(resultKeys(app))")
    XCTAssertEqual(NotificationsUI.springboard.alerts.count, 0, "Springboard asked for permission")
    XCTAssertFalse(app.element(Identifiers.pairingEnable).exists, "the enable confirmation showed")
    let redeem = try await harness.waitForPush(.pairingRedeem, timeout: 2)
    XCTAssertNil(redeem, "a redeem was sent to a server without push")
    finishResult(app)

    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.scrollTo(app.element(Identifiers.settingsDiagnosticsRow)), "Settings has no Diagnostics row")
    XCTAssertFalse(app.element(Identifiers.notificationsHeader).exists,
                   "Settings shows a Notifications section for a server without push")
  }

  // MARK: Re-pair the push server

  /// A link for the push server re-pairs: the old registration is deleted, then the new token is redeemed.
  @MainActor
  func testRepair() async throws {
    let (harness, app) = try await launchSeeded()
    harness.clearRecordedRequests()
    try openPairing(app, harness: harness, mock: harness.primary)

    XCTAssertTrue(app.element(Identifiers.pairingRepair).waitForExistence(timeout: 15), "no re-pair confirmation")
    expectTitle(app, contains: serverName(harness.primary))
    confirm(app)
    XCTAssertTrue(app.element(Identifiers.pairingResult("redeemed")).waitForExistence(timeout: 20),
                  "no redeemed result: \(resultKeys(app))")

    let requests = try await harness.primary.recordedRequests()
    let delete = requests.firstIndex { $0.operation == .deviceRemove }
    let redeem = requests.firstIndex { $0.operation == .pairingRedeem }
    XCTAssertNotNil(delete, "no DELETE before the re-pair")
    XCTAssertNotNil(redeem, "no redeem")
    if let delete, let redeem { XCTAssertLessThan(delete, redeem, "the redeem was sent before the DELETE") }
    finishResult(app)
  }

  // MARK: Move push to another server

  /// A link for another server moves push: the confirmation names both, the old server is unregistered, and Settings
  /// shows On for the new server.
  @MainActor
  func testMove() async throws {
    let (harness, app) = try await launchSeeded(count: 2)
    let (a, b) = (harness.mocks[0], harness.mocks[1])
    harness.clearRecordedRequests()
    try openPairing(app, harness: harness, mock: b)

    XCTAssertTrue(app.element(Identifiers.pairingMove).waitForExistence(timeout: 15), "no move confirmation")
    expectTitle(app, contains: "from \(serverName(a)) to \(serverName(b))")
    confirm(app)
    XCTAssertTrue(app.element(Identifiers.pairingResult("redeemed")).waitForExistence(timeout: 20),
                  "no redeemed result: \(resultKeys(app))")
    XCTAssertFalse(app.element(Identifiers.pairingResultOldServer).exists, "a warning showed for a reachable server")
    finishResult(app)

    let delete = try await harness.waitForPush(.deviceRemove, on: a, timeout: 5)
    XCTAssertNotNil(delete, "the old server recorded no DELETE")
    let redeem = try await harness.waitForPush(.pairingRedeem, status: 201, on: b, timeout: 5)
    XCTAssertNotNil(redeem, "the new server recorded no redeem")

    try openNotifications(app)
    expectStatus(app, key: "on", label: "On for")
    let server = app.element(Identifiers.notificationsServer)
    XCTAssertTrue(server.waitForExistence(timeout: 5))
    XCTAssertTrue(server.label.contains(serverName(b)), "the push server row names no server: \(server.label)")
    let puts = try await harness.waitForPush(.deviceRegister, status: 200, on: b, timeout: 5)
    XCTAssertNotNil(puts, "B recorded no PUT: push is not on for B")
  }

  // MARK: Move away from an unreachable server

  /// Moving away from an unreachable server still succeeds, warns in the result, and leaves a warn notice and a
  /// Settings warning that stay until dismissed.
  @MainActor
  func testMoveOldServerUnreachable() async throws {
    let (harness, app) = try await launchSeeded(count: 2)
    let (a, b) = (harness.mocks[0], harness.mocks[1])
    try await a.apply(.unreachable)
    try openPairing(app, harness: harness, mock: b)

    XCTAssertTrue(app.element(Identifiers.pairingMove).waitForExistence(timeout: 15), "no move confirmation")
    confirm(app)
    XCTAssertTrue(app.element(Identifiers.pairingResult("redeemed")).waitForExistence(timeout: 30),
                  "no redeemed result: \(resultKeys(app))")
    XCTAssertTrue(app.element(Identifiers.pairingResultOldServer).waitForExistence(timeout: 5),
                  "the result has no old-server warning")
    finishResult(app)

    let notice = app.element(Identifiers.noticeBanner(tone: "warn"))
    XCTAssertTrue(notice.waitForExistence(timeout: 10), "no warn notice after the move")
    try app.sectionTab("alerts").tap()
    XCTAssertTrue(notice.waitForExistence(timeout: 3), "the warn notice went away on a tab switch")

    try openNotifications(app)
    let warning = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND NOT (identifier ENDSWITH %@)",
      Identifiers.notificationsWarningPrefix, ".dismiss")).firstMatch
    XCTAssertTrue(MonitoringUI.reveal(app, warning, named: "warning row").exists, "no Settings warning")
    XCTAssertTrue(notice.exists, "the warn notice went away before it was dismissed")

    let uuid = String(warning.identifier.dropFirst(Identifiers.notificationsWarningPrefix.count))
    let dismiss = app.buttons[Identifiers.notificationsWarningDismiss(uuid)]
    XCTAssertTrue(dismiss.waitForExistence(timeout: 5), "the warning has no Dismiss")
    dismiss.tap()
    XCTAssertTrue(warning.waitForNonExistence(timeout: 5), "Dismiss did not remove the warning")
    XCTAssertTrue(notice.waitForNonExistence(timeout: 5), "dismissing the warning left its notice")
  }

  // MARK: Invalid display name

  /// An invalid display name shows the problem on Confirm and sends nothing.
  @MainActor
  func testInvalidName() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    harness.clearRecordedRequests()
    try openPairing(app, harness: harness, mock: harness.primary)
    XCTAssertTrue(app.element(Identifiers.pairingEnable).waitForExistence(timeout: 15), "no enable confirmation")

    let field = app.textFields[Identifiers.pairingDisplayNameField]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "no display-name field")
    field.tap()
    let length = (field.value as? String)?.count ?? 0
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: length + 4))
    field.typeText("!")
    let confirmButton = app.buttons[Identifiers.pairingConfirm]
    if !confirmButton.isHittable { field.typeText("\n") }
    if confirmButton.isHittable { confirmButton.tap() }

    XCTAssertTrue(app.element(Identifiers.pairingDisplayNameProblem).waitForExistence(timeout: 5),
                  "no display-name problem")
    XCTAssertTrue(app.element(Identifiers.pairingEnable).exists, "the confirmation went away")
    let redeem = try await harness.waitForPush(.pairingRedeem, timeout: 3)
    XCTAssertNil(redeem, "a redeem was sent with an invalid name")
    let all = try await harness.primary.recordedRequests()
    let push: Set<ContractOperation> = [.pairingRedeem, .deviceRegister, .deviceRemove]
    XCTAssertTrue(all.filter { $0.operation.map(push.contains) ?? false }.isEmpty, "a push request was sent")
  }

  /// Every failing redeem scenario shows the result its error maps to. One launch: each run ends on its result and
  /// Done, and the next pair link opens a fresh sheet.
  @MainActor
  func testRefusals() async throws {
    executionTimeAllowance = 240
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    let cases: [(scenario: String, key: String)] = [
      ("pairing-refused", "tokenRefused"),
      ("device-cap-reached", "capReached"),
      ("rate-limited", "rateLimited"),
      ("push-unavailable", "pushUnavailable"),
      ("invalid-request", "serverError"),
      ("payload-too-large", "serverError"),
      ("push-not-configured", "notSetUp"),
      ("server-error", "serverError"),
      ("timeout", "timedOut"),
    ]
    for (scenario, key) in cases {
      try await harness.select(scenario: scenario, for: .pairingRedeem)
      harness.clearRecordedRequests()
      try openPairing(app, harness: harness, mock: harness.primary)
      XCTAssertTrue(app.element(Identifiers.pairingEnable).waitForExistence(timeout: 15),
                    "\(scenario): no enable confirmation")
      confirm(app)
      let result = app.element(Identifiers.pairingResult(key))
      XCTAssertTrue(result.waitForExistence(timeout: scenario == "timeout" ? 25 : 15),
                    "\(scenario): expected pairing.result.\(key), found \(resultKeys(app))")
      let redeems = try await harness.primary.recordedRequests().filter { $0.operation == .pairingRedeem }
      XCTAssertEqual(redeems.count, 1, "\(scenario): expected exactly one redeem")
      finishResult(app)
    }
  }

  // MARK: Connect link during the enable confirmation

  /// A connect link arriving while the enable confirmation is up takes the pairing sheet down and is shown by
  /// onboarding's confirm sheet.
  @MainActor
  func testSecondLinkYields() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    harness.clearRecordedRequests()
    try openPairing(app, harness: harness, mock: harness.primary)
    let enable = app.element(Identifiers.pairingEnable)
    XCTAssertTrue(enable.waitForExistence(timeout: 15), "no enable confirmation")

    try NotificationsUI.deliverPairLink(app, "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com")
    XCTAssertTrue(enable.waitForNonExistence(timeout: 10), "the pairing sheet did not yield")
    XCTAssertTrue(app.element(Identifiers.confirmSheet).waitForExistence(timeout: 10),
                  "onboarding's confirm sheet did not show the second link")
    let redeem = try await harness.waitForPush(.pairingRedeem, timeout: 2)
    XCTAssertNil(redeem, "the yielded pairing redeemed")
  }

  // MARK: Helpers

  /// Starts push-capable mocks and launches seeded on (the first mock is the push server).
  @MainActor
  private func launchSeeded(count: Int = 1, file: StaticString = #filePath, line: UInt = #line)
    async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(self, count: count, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }, file: file, line: line)
    return (harness, app)
  }

  /// Delivers the Debug pair link for `mock` and waits for the pairing sheet.
  @MainActor
  private func openPairing(_ app: XCUIApplication, harness: MockHarness, mock: any MockControlling,
                           file: StaticString = #filePath, line: UInt = #line) throws {
    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: mock, in: harness), file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForExistence(timeout: 15), "the pairing sheet did not open",
                  file: file, line: line)
  }

  /// The saved name of `mock`: the default nickname is the host, so every loopback mock is "127.0.0.1" (the move
  /// title then reads "from 127.0.0.1 to 127.0.0.1"; the requests recorded on each mock tell them apart).
  private func serverName(_ mock: any MockControlling) -> String {
    mock.baseURL.host() ?? "127.0.0.1"
  }

  /// Asserts the confirmation title names `text`.
  @MainActor
  private func expectTitle(_ app: XCUIApplication, contains text: String,
                           file: StaticString = #filePath, line: UInt = #line) {
    let title = app.element(Identifiers.pairingTitle)
    XCTAssertTrue(title.waitForExistence(timeout: 5), "the confirmation has no title", file: file, line: line)
    XCTAssertTrue(title.label.contains(text), "the title '\(title.label)' does not name \(text)",
                  file: file, line: line)
  }

  /// Taps Confirm on the confirmation.
  @MainActor
  private func confirm(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let button = app.buttons[Identifiers.pairingConfirm]
    XCTAssertTrue(button.waitForExistence(timeout: 5), "the confirmation has no Confirm", file: file, line: line)
    button.tap()
  }

  /// Taps Done on the result and waits for the sheet to close.
  @MainActor
  private func finishResult(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let done = app.buttons[Identifiers.pairingResultDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the result has no Done", file: file, line: line)
    done.tap()
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForNonExistence(timeout: 10),
                  "the pairing sheet did not close", file: file, line: line)
  }

  /// The `pairing.result.<key>` identifiers on screen, for failure messages.
  @MainActor
  private func resultKeys(_ app: XCUIApplication) -> [String] {
    MonitoringUI.elements(app, prefix: "pairing.").allElementsBoundByIndex.map(\.identifier)
  }

  /// Shows Settings and scrolls to the Notifications section.
  @MainActor
  private func openNotifications(_ app: XCUIApplication, file: StaticString = #filePath,
                                 line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    MonitoringUI.reveal(app, Identifiers.notificationsHeader, file: file, line: line)
  }

  /// Waits for the Settings status to be `key` (its own identifier, or the combined group reading `label` first).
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
}
