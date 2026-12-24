import XCTest
import PulseKit
import PulseMock

/// Where a notification tap lands: a running app, a cold launch, a push server that is not the active one,
/// an unreachable push server with the later hand-off, a server that is no longer saved, push moved to another
/// server, an invalid fingerprint, the resolved, summary and test notifications, and a tap held behind a pairing sheet.
///
/// Every case starts a push-capable mock and launches seeded on with the stub APNs token and granted permission.
/// Notifications are posted by the Debug injector, which uses the real system authorization, so Springboard's prompt
/// is answered after launch. Every alert tap ends in `assertLanded` with the injected fixture's title; reaching the
/// Alerts tab is never a pass. The mock's `typical` alerts name the targeted alert `HostDown`, so each case renames
/// it to the fixture's title on the push server: the detail then shows the tapped alert, from that server.
final class NotificationTapUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    // This class terminates and relaunches the app.
    executionTimeAllowance = 240
    // Notification Center persists across tests and launches.
    await MainActor.run { NotificationsUI.clearDelivered(XCUIApplication()) }
  }

  // MARK: Running app

  /// A tap on the banner of a running app opens the live alert detail.
  @MainActor
  func testTapRunningAlert() async throws {
    let (_, app) = try await launchSeeded()
    let text = try fixtureText("firing-critical")
    try app.sectionTab("settings").tap()

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical")
    banner.tap()

    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 15)
  }

  // MARK: Cold launch

  /// A tap on a Notification Center cell after the app was terminated launches it and lands on the alert detail, or
  /// on the payload-only "Server unreachable" sheet when the 1.5 s tap readiness hold expired first. Never the
  /// Alerts tab, Overview or "No longer connected".
  @MainActor
  func testTapColdLaunch() async throws {
    let text = try fixtureText("firing-critical")
    let (_, app) = try await launchSeeded { config in
      config.stickyArguments = true
      config.injectNotifications = ["firing-critical"]
    }
    NotificationsUI.allowIfPrompted(timeout: 3)
    // The launch injection posts after start; its banner proves it was delivered (it may already be gone).
    _ = NotificationsUI.banner(titled: text.title).waitForExistence(timeout: 10)

    let relaunched = NotificationsUI.coldLaunchByTapping(app, title: text.title)

    let detail = TapDestination.alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title)
    let sheet = TapDestination.payloadOnly(label: .unreachable)
    let detailElement = detail.element(in: relaunched)
    let sheetElement = sheet.element(in: relaunched)
    let either = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      detailElement.exists || sheetElement.exists
    }, object: nil)
    let found = await XCTWaiter().fulfillment(of: [either], timeout: 20)
    XCTAssertEqual(found, .completed, "the cold tap reached neither alert detail nor the payload-only sheet")
    XCTAssertFalse(relaunched.element(TapDestination.PayloadOnlyLabelID.noLongerConnected.rawValue).exists,
                   "the cold tap was labelled no longer connected")
    // A sheet shown after the hold expired is attributed late and hands off to the live detail once the (reachable)
    // mock server is live, so the sheet may be replaced at any moment. Let a hand-off finish before judging it.
    _ = detailElement.waitForExistence(timeout: 15)
    if detailElement.exists {
      assertLanded(on: detail, in: relaunched, timeout: 5)
    } else {
      assertLanded(on: sheet, in: relaunched, timeout: 5)
    }
  }

  // MARK: Push server not active

  /// With push on server B and server A active, a tap switches to B (the switch banner shows) and opens the alert
  /// detail on B (A's alert keeps the mock name, so the fixture title proves the server).
  @MainActor
  func testTapNonActiveServer() async throws {
    let text = try fixtureText("firing-critical")
    // The seed pairs the first saved server (mocks[0], B); the last one (mocks[1], A) is active.
    let (_, app) = try await launchSeeded(count: 2) { _ in } prepare: { harness in
      try await self.renameTargetedAlert(harness, on: harness.mocks[0], to: text.title)
    }
    try app.sectionTab("settings").tap()

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical")
    banner.tap()

    XCTAssertTrue(app.element(Identifiers.switchBanner).waitForExistence(timeout: 10),
                  "no server-switch banner after tapping a notification for the inactive push server")
    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 30)
  }

  /// The same switch from Notification Center, with the Alerts tab shown before the tap. The tap then selects
  /// Overview, switches server, selects Alerts again and pushes the detail while the app is still coming to the front;
  /// done in one step, that left a blank screen under the back button.
  @MainActor
  func testTapNonActiveServerAfterShowingAlerts() async throws {
    let text = try fixtureText("firing-critical")
    let (_, app) = try await launchSeeded(count: 2) { _ in } prepare: { harness in
      try await self.renameTargetedAlert(harness, on: harness.mocks[0], to: text.title)
    }
    try MonitoringUI.showAlerts(app)

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    try waitForBannerToPass(text.title, in: app)
    XCUIDevice.shared.press(.home)
    let cell = NotificationsUI.notificationCenterCell(titled: text.title)
    XCTAssertTrue(cell.waitForExistence(timeout: 10), "no Notification Center cell for \(text.title)")
    XCTAssertTrue(NotificationsUI.tapCell(cell, opening: app), "tapping the notification did not open the app")

    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 15)
  }

  // MARK: A sheet of the current screen open

  /// A tap while the Alerts filter sheet is open, for a server that is not active: the sheet closes and the tap ends on
  /// the alert. The tap's own sheet used to be presented over the filter sheet and stayed blank.
  @MainActor
  func testTapNonActiveServerOverFilterSheet() async throws {
    let text = try fixtureText("firing-critical")
    let (_, app) = try await launchSeeded(count: 2) { _ in } prepare: { harness in
      try await self.renameTargetedAlert(harness, on: harness.mocks[0], to: text.title)
    }
    try await tapOverFilterSheet(app, title: text.title)
  }

  /// As above on the active server, where the filter sheet used to stay on top of the alert.
  @MainActor
  func testTapActiveServerOverFilterSheet() async throws {
    let text = try fixtureText("firing-critical")
    let (_, app) = try await launchSeeded()
    try await tapOverFilterSheet(app, title: text.title)
  }

  /// A tap while Settings' rename sheet is open: the sheet closes, with what was typed in it, and nothing is renamed.
  @MainActor
  func testTapOverRenameSheet() async throws {
    let text = try fixtureText("firing-critical")
    let (harness, app) = try await launchSeeded()
    try app.sectionTab("settings").tap()
    let row = app.serverRows(port: harness.primary.baseURL.mockPort).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 10), "no Settings row for the server")
    row.press(forDuration: 1.2)
    let rename = app.buttons["Rename"]
    XCTAssertTrue(rename.waitForExistence(timeout: 5), "the row has no Rename menu item")
    rename.tap()
    let field = app.textFields[Identifiers.settingsRenameField]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "the rename sheet has no field")
    field.tap()
    field.typeText("Typed")

    try tapBanner(app, title: text.title)
    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 15)
    assertUncovered(app, by: field)
    try app.sectionTab("settings").tap()
    XCTAssertTrue(row.waitForExistence(timeout: 10))
    XCTAssertFalse(row.label.contains("Typed"), "the tap saved the unfinished name")
  }

  // MARK: One of the router's own dialogs open

  /// A tap while "Couldn't open link" is up: the alert closes and the tap ends on the uncovered alert detail. The
  /// failure alert used to stay on top of it.
  @MainActor
  func testTapActiveServerOverRouteAlert() async throws {
    let text = try fixtureText("firing-critical")
    let (_, app) = try await launchSeeded()
    try app.sectionTab("settings").tap()
    try deliverAndLetBannerPass(app, title: text.title)

    try MonitoringUI.deliver(app, "nonsense")
    let alert = app.alerts[Identifiers.routeAlertTitle]
    XCTAssertTrue(alert.waitForExistence(timeout: 10), "no route alert")
    try tapInNotificationCenter(app, title: text.title)

    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 15)
    assertUncovered(app, by: alert)
  }

  /// A tap for the push server while "Switch server?" asks about it: the question closes unanswered and the tap
  /// switches and ends on the alert. The tap's own sheet used to be presented over the question and the alert was
  /// never reached.
  @MainActor
  func testTapNonActiveServerOverSwitchQuestion() async throws {
    let text = try fixtureText("firing-critical")
    let (harness, app) = try await launchSeeded(count: 2) { _ in } prepare: { harness in
      try await self.renameTargetedAlert(harness, on: harness.mocks[0], to: text.title)
    }
    let pushServer = try MonitoringUI.serverParam(app, port: harness.mocks[0].baseURL.mockPort)
    try MonitoringUI.showAlerts(app)
    try deliverAndLetBannerPass(app, title: text.title)

    try MonitoringUI.deliver(app, "alerts?tab=firing&\(pushServer)")
    let question = app.staticTexts["Switch server?"]
    XCTAssertTrue(question.waitForExistence(timeout: 10), "no switch question")
    try tapInNotificationCenter(app, title: text.title)

    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 30)
    assertUncovered(app, by: question)
  }

  // MARK: Unreachable push server and hand-off

  /// With the push server unreachable, a tap shows the payload-only sheet labelled "Server unreachable", with the
  /// hand-off note and the payload's own title and body. When the server is back, the sheet hands off to the live
  /// alert detail.
  @MainActor
  func testTapUnreachableThenHandoff() async throws {
    let text = try fixtureText("firing-critical")
    let (harness, app) = try await launchSeeded()
    let chrome = app.element(Identifiers.chromeServer)

    try await harness.primary.apply(.unreachable)
    try await expectAttribute(chrome, NSPredicate(format: "NOT (label ENDSWITH %@)", ". \(StateText.live)."),
                              timeout: 40, description: "leave the live state")

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical")
    banner.tap()

    assertLanded(on: .payloadOnly(label: .unreachable), in: app, timeout: 15)
    XCTAssertTrue(app.element(Identifiers.payloadOnlyHandoff).waitForExistence(timeout: 5), "no hand-off note")
    let title = app.element(Identifiers.payloadOnlyTitle)
    XCTAssertTrue(title.waitForExistence(timeout: 5))
    XCTAssertEqual(title.label, text.title, "the payload-only title is not the fixture's aps.alert.title")
    let body = app.element(Identifiers.payloadOnlyBody)
    XCTAssertTrue(body.waitForExistence(timeout: 5))
    XCTAssertEqual(body.label, text.body, "the payload-only body is not the fixture's aps.alert.body")

    try await harness.primary.apply(.normal)
    // The automatic reconnect backs off for up to a minute; a return to the foreground reconnects at once.
    let detail = app.element(Identifiers.alertDetailRoot)
    for _ in 0..<3 where !detail.exists {
      XCUIDevice.shared.press(.home)
      app.activate()
      XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
      _ = detail.waitForExistence(timeout: 25)
    }
    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 10)
    XCTAssertFalse(app.element(Identifiers.payloadOnlySheet).exists, "the payload-only sheet stayed after hand-off")
  }

  // MARK: Server no longer saved

  /// A notification for a server that is no longer saved opens the payload-only sheet labelled "No longer
  /// connected". The push server (mocks[0]) is removed in Settings while another server (mocks[1]) stays active.
  /// Removal withdraws delivered notifications, so the alert is injected again after the removal; it is then
  /// delivered after the removed server's push epoch ended and is never attributed to a saved server.
  @MainActor
  func testTapNoLongerSaved() async throws {
    let text = try fixtureText("firing-critical")
    let (harness, app) = try await launchSeeded(count: 2)
    try app.sectionTab("settings").tap()

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical")
    XCTAssertTrue(banner.waitForNonExistence(timeout: 20), "the banner did not go away")
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

    removeServer(harness.mocks[0], in: app)

    if NotificationsUI.notificationCount(titled: text.title) == 0 {
      // Clean-up on removal withdrew it: deliver it again, now outside any saved server's push epoch.
      app.activate()
      XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
      try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
      XCTAssertTrue(NotificationsUI.banner(titled: text.title).waitForExistence(timeout: 10),
                    "no banner for the alert injected after the removal")
      XCTAssertTrue(NotificationsUI.banner(titled: text.title).waitForNonExistence(timeout: 20),
                    "the banner did not go away")
    }

    let cell = NotificationsUI.notificationCenterCell(titled: text.title)
    XCTAssertTrue(cell.waitForExistence(timeout: 10), "no Notification Center cell for \(text.title)")
    XCTAssertTrue(NotificationsUI.tapCell(cell, opening: app), "tapping the notification did not open the app")

    assertLanded(on: .payloadOnly(label: .noLongerConnected), in: app, timeout: 15)
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).exists, "a removed server's alert opened alert detail")
  }

  // MARK: Earlier push epoch

  /// A notification from an earlier push epoch is not attributed to the current push server: after push moves from
  /// A (mocks[0]) to B (mocks[1]), tapping it opens the payload-only sheet labelled "No longer connected".
  ///
  /// Every release of a push server withdraws its delivered notifications (clean-up on move), and enabling push
  /// without a release does not, so the only earlier-epoch notification that can still be in Notification Center
  /// when B is the push server is one delivered while push was off between the two. The case therefore moves away
  /// from A with a pair link for B whose redeem B refuses (A is released, push ends off), injects again if the
  /// clean-up withdrew A's notification, and then enables push on B with a second pair link.
  @MainActor
  func testTapMovedAway() async throws {
    let text = try fixtureText("firing-critical")
    let (harness, app) = try await launchSeeded(count: 2)
    let (a, b) = (harness.mocks[0], harness.mocks[1])
    try app.sectionTab("settings").tap()

    // Delivered while A is the push server.
    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    try waitForBannerToPass(text.title, in: app)

    // Move away from A with a pair link for B; B refuses the redeem, so A is released and push ends off.
    try await harness.select(scenario: "pairing-refused", for: .pairingRedeem, on: b)
    harness.clearRecordedRequests()
    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: b, in: harness))
    XCTAssertTrue(app.element(Identifiers.pairingMove).waitForExistence(timeout: 15), "no move confirmation")
    tapPairingButton(Identifiers.pairingConfirm, in: app)
    XCTAssertTrue(app.element(Identifiers.pairingResult("tokenRefused")).waitForExistence(timeout: 20),
                  "the move did not end on B's refusal")
    tapPairingButton(Identifiers.pairingResultDone, in: app)
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForNonExistence(timeout: 10))
    let released = try await harness.waitForPush(.deviceRemove, on: a, timeout: 5)
    XCTAssertNotNil(released, "A recorded no DELETE: push did not move away from A")

    if NotificationsUI.notificationCount(titled: text.title) == 0 {
      // The move withdrew A's notification: deliver it again, now after A's epoch ended and before B's begins.
      app.activate()
      XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
      try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
      try waitForBannerToPass(text.title, in: app)
    }

    // Push moves on to B: a second pair link for B, now redeemed.
    try await harness.select(scenario: "redeemed", for: .pairingRedeem, on: b)
    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: b, in: harness))
    XCTAssertTrue(app.element(Identifiers.pairingEnable).waitForExistence(timeout: 15), "no enable confirmation")
    tapPairingButton(Identifiers.pairingConfirm, in: app)
    XCTAssertTrue(app.element(Identifiers.pairingResult("redeemed")).waitForExistence(timeout: 20),
                  "push did not move to B")
    tapPairingButton(Identifiers.pairingResultDone, in: app)
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForNonExistence(timeout: 10))
    let registered = try await harness.waitForPush(.deviceRegister, status: 200, on: b, timeout: 10)
    XCTAssertNotNil(registered, "B recorded no PUT: push is not on for B")

    let cell = NotificationsUI.notificationCenterCell(titled: text.title)
    XCTAssertTrue(cell.waitForExistence(timeout: 10), "no Notification Center cell for \(text.title)")
    XCTAssertTrue(NotificationsUI.tapCell(cell, opening: app), "tapping the notification did not open the app")

    assertLanded(on: .payloadOnly(label: .noLongerConnected), in: app, timeout: 15)
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).exists,
                   "an earlier epoch's notification opened alert detail on the current push server")
  }

  // MARK: Invalid fingerprint

  /// A notification whose fingerprint fails the pattern opens the Overview root; alert detail never appears.
  @MainActor
  func testTapInvalidFingerprint() async throws {
    let (_, app) = try await launchSeeded()
    let text = try fixtureText("firing-critical")
    // Start away from Overview, so landing there is the tap's doing.
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForNonExistence(timeout: 5))

    try NotificationsUI.deliverDebugNotify(app, scenario: "debug-invalid-fingerprint")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "the invalid-fingerprint notification was not presented")
    banner.tap()

    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 15),
                  "the invalid-fingerprint notification did not open Overview")
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).waitForExistence(timeout: 3),
                   "the invalid-fingerprint notification opened alert detail")
  }

  // MARK: Tap held behind a pairing sheet

  /// A tap while a pairing sheet is up is held: no alert detail opens under the sheet. When the sheet closes (Not
  /// Now), the held route is delivered and the live alert detail opens. Push is on, so the pair link for the same
  /// server shows the re-pair confirmation; declining it leaves push on.
  @MainActor
  func testTapDuringPairingSheet() async throws {
    let text = try fixtureText("firing-critical")
    let (harness, app) = try await launchSeeded()
    try app.sectionTab("settings").tap()

    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: harness.primary, in: harness))
    let confirmation = app.element(Identifiers.pairingRepair)
    XCTAssertTrue(confirmation.waitForExistence(timeout: 15), "no pairing confirmation")

    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical")
    banner.tap()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))

    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).waitForExistence(timeout: 3),
                   "the tap opened alert detail while the pairing sheet was up")
    XCTAssertTrue(confirmation.exists, "the tap closed the pairing sheet")

    tapPairingButton(Identifiers.pairingDecline, in: app)
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForNonExistence(timeout: 10),
                  "the pairing sheet did not close")
    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 15)
  }

  // MARK: Resolved notification

  /// A resolved notification (passive, so delivered to Notification Center without a banner) opens the alert detail.
  @MainActor
  func testTapResolved() async throws {
    let (_, app) = try await launchSeeded()
    let text = try fixtureText("resolved")
    try app.sectionTab("settings").tap()

    try NotificationsUI.deliverDebugNotify(app, scenario: "resolved")
    NotificationsUI.allowIfPrompted(timeout: 3)
    NotificationsUI.openNotificationCenter()
    let cell = NotificationsUI.notificationCells(titled: text.title)
      .matching(NSPredicate(format: "label CONTAINS %@", text.body)).firstMatch
    XCTAssertTrue(cell.waitForExistence(timeout: 10), "the resolved notification was not delivered")
    XCTAssertTrue(NotificationsUI.tapCell(cell, opening: app),
                  "tapping the resolved notification did not open the app")

    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: text.title),
                 in: app, timeout: 15)
  }

  /// A summary notification is not an alert tap: it opens the Alerts list root, never an alert detail.
  @MainActor
  func testTapSummary() async throws {
    let (_, app) = try await launchSeeded()
    let text = try fixtureText("summary-mixed")
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.alertsRoot).waitForNonExistence(timeout: 5))

    try NotificationsUI.deliverDebugNotify(app, scenario: "summary-mixed")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for summary-mixed")
    banner.tap()

    XCTAssertTrue(app.element(Identifiers.alertsRoot).waitForExistence(timeout: 15),
                  "the summary notification did not open the Alerts list")
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).exists, "the summary notification opened alert detail")
  }

  /// The test notification opens the Overview root.
  @MainActor
  func testTapTest() async throws {
    let (_, app) = try await launchSeeded()
    let text = try fixtureText("test")
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForNonExistence(timeout: 5))

    try NotificationsUI.deliverDebugNotify(app, scenario: "test")
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: text.title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for the test notification")
    banner.tap()

    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 15),
                  "the test notification did not open Overview")
    XCTAssertFalse(app.element(Identifiers.alertDetailRoot).exists, "the test notification opened alert detail")
  }

  // MARK: Helpers

  /// Opens the Alerts filter sheet, taps the notification's banner and expects the uncovered alert.
  @MainActor
  private func tapOverFilterSheet(_ app: XCUIApplication, title: String, file: StaticString = #filePath,
                                  line: UInt = #line) async throws {
    try MonitoringUI.showAlerts(app, file: file, line: line)
    app.buttons[Identifiers.alertsFilters].tap()
    let sheet = app.element(Identifiers.alertsFacetSheet)
    XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the filter sheet did not open", file: file, line: line)

    try tapBanner(app, title: title, file: file, line: line)
    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint, title: title),
                 in: app, timeout: 20, file: file, line: line)
    assertUncovered(app, by: sheet, file: file, line: line)
  }

  /// Delivers `firing-critical` and taps its banner.
  @MainActor
  private func tapBanner(_ app: XCUIApplication, title: String, file: StaticString = #filePath,
                         line: UInt = #line) throws {
    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical", file: file, line: line)
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for \(title)", file: file, line: line)
    banner.tap()
  }

  /// Delivers `firing-critical` and waits until its banner has gone, leaving the app in front.
  @MainActor
  private func deliverAndLetBannerPass(_ app: XCUIApplication, title: String, file: StaticString = #filePath,
                                       line: UInt = #line) throws {
    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical", file: file, line: line)
    NotificationsUI.allowIfPrompted(timeout: 3)
    try waitForBannerToPass(title, in: app, file: file, line: line)
  }

  /// Opens the notification from Notification Center. With an alert or dialog up in the app, a tap on a banner would
  /// make XCUITest dismiss that alert first, which is not what an operator's tap does.
  @MainActor
  private func tapInNotificationCenter(_ app: XCUIApplication, title: String, file: StaticString = #filePath,
                                       line: UInt = #line) throws {
    XCUIDevice.shared.press(.home)
    let cell = NotificationsUI.notificationCenterCell(titled: title)
    XCTAssertTrue(cell.waitForExistence(timeout: 10), "no Notification Center cell for \(title)", file: file, line: line)
    XCTAssertTrue(NotificationsUI.tapCell(cell, opening: app), "tapping the notification did not open the app",
                  file: file, line: line)
  }

  /// `sheet` is gone and nothing else covers the detail.
  @MainActor
  private func assertUncovered(_ app: XCUIApplication, by sheet: XCUIElement, file: StaticString = #filePath,
                               line: UInt = #line) {
    XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the sheet is still on top of the alert", file: file, line: line)
    XCTAssertFalse(app.element(Identifiers.payloadOnlySheet).exists, "the payload sheet stayed", file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.alertDetailName).isHittable, "the alert is covered", file: file, line: line)
  }

  /// Starts `count` push-capable mocks, renames the targeted alert on the first (the seeded push server) unless
  /// `prepare` is given, and launches seeded on with the stub token and granted permission. The last mock is active.
  @MainActor
  private func launchSeeded(count: Int = 1, file: StaticString = #filePath, line: UInt = #line,
                            _ configure: (inout LaunchConfiguration) -> Void = { _ in },
                            prepare: ((MockHarness) async throws -> Void)? = nil)
    async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(self, count: count, configuration: .init(pushCapability: true))
    if let prepare {
      try await prepare(harness)
    } else {
      try await renameTargetedAlert(harness, on: harness.mocks[0], to: NotificationsUI.firingCriticalTitle)
    }
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      configure(&config)
    }, file: file, line: line)
    return (harness, app)
  }

  /// Waits for the banner titled `title` to show and go away, then brings the app back to the foreground.
  @MainActor
  private func waitForBannerToPass(_ title: String, in app: XCUIApplication,
                                   file: StaticString = #filePath, line: UInt = #line) throws {
    let banner = NotificationsUI.banner(titled: title)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for \(title)", file: file, line: line)
    XCTAssertTrue(banner.waitForNonExistence(timeout: 20), "the banner did not go away", file: file, line: line)
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), file: file, line: line)
  }

  /// Taps the pairing-sheet button `identifier`.
  @MainActor
  private func tapPairingButton(_ identifier: String, in app: XCUIApplication,
                                file: StaticString = #filePath, line: UInt = #line) {
    let button = app.buttons[identifier]
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(identifier) button", file: file, line: line)
    button.tap()
  }

  /// Removes the saved server for `mock` through its Settings row's Remove swipe action and the confirmation, and
  /// waits for its row to go away. The app must show Settings.
  @MainActor
  private func removeServer(_ mock: any MockControlling, in app: XCUIApplication,
                            file: StaticString = #filePath, line: UInt = #line) {
    let row = app.serverRows(port: mock.baseURL.mockPort).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 10), "no Settings row for the server", file: file, line: line)
    row.swipeLeft()
    let remove = app.buttons.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ OR label == %@", "settings.server.remove.", "Remove")).firstMatch
    XCTAssertTrue(remove.waitForExistence(timeout: 5), "the row has no Remove swipe action", file: file, line: line)
    remove.tap()
    let confirm = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                   Identifiers.settingsRemoveConfirm, "Remove server")).firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no removal confirmation", file: file, line: line)
    confirm.tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 15), "the server row is still listed", file: file, line: line)
  }

  /// Serves `typical` alerts on `mock` with the alert the push payloads target renamed to `title`.
  @MainActor
  private func renameTargetedAlert(_ harness: MockHarness, on mock: any MockControlling, to title: String)
    async throws {
    let body = try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        guard alert["fingerprint"] as? String == NotificationsUI.firingCriticalFingerprint else { return }
        alert["name"] = title
        var labels = alert["labels"] as? [String: Any] ?? [:]
        labels["alertname"] = title
        alert["labels"] = labels
      }
    }
    try await harness.overrideBody(body, for: .alerts, on: mock)
  }

  /// The `aps.alert` title and body of the push-payload fixture `scenario`.
  private func fixtureText(_ scenario: String, file: StaticString = #filePath, line: UInt = #line)
    throws -> (title: String, body: String) {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: "push-payload", kind: .payload, scenario: scenario)
    let object = try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any]
    let aps = try XCTUnwrap(object?["aps"] as? [String: Any], "\(scenario) has no aps", file: file, line: line)
    let alert = try XCTUnwrap(aps["alert"] as? [String: Any], "\(scenario) has no aps.alert", file: file, line: line)
    let title = try XCTUnwrap(alert["title"] as? String, "\(scenario) has no aps.alert.title", file: file, line: line)
    let body = try XCTUnwrap(alert["body"] as? String, "\(scenario) has no aps.alert.body", file: file, line: line)
    return (title, body)
  }
}
