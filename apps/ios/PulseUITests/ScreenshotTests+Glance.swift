import XCTest
import PulseKit
import PulseMock

/// The glance screenshot states, with `-ax5` appended to a name at that text size:
/// - the Debug widget gallery, one test per family and variant, one image per gallery state, named
///   `gallery-<family>-<state>-<variant>`;
/// - a followed alert's Live Activity, one test per state and place, each in light and dark:
///   `liveactivity-coversheet-<state>-<appearance>` and `liveactivity-island-<compact|expanded>-<state>-<appearance>`;
/// - the write controls in alert detail, the silence form, and the notices a notification action leaves in Notification
///   Center, one test per state, each in light and dark: `detail-writes-<state>-<appearance>`,
///   `silence-form-<state>-<appearance>` and `notice-<state>-<appearance>`.
///
/// The gallery's fixtures are fixed, so two runs show the same data; the other images also show the clock.
/// Like the rest of the class, these run only in the Screenshots plan and never compare pixels.
extension ScreenshotTests {
  // MARK: Widget gallery

  @MainActor func testGallery_systemSmall_light() throws { try captureGallery(family: "systemSmall", variant: "light") }
  @MainActor func testGallery_systemSmall_dark() throws { try captureGallery(family: "systemSmall", variant: "dark") }
  @MainActor func testGallery_systemSmall_tinted() throws {
    try captureGallery(family: "systemSmall", variant: "tinted")
  }
  @MainActor func testGallery_systemSmall_standByNight() throws {
    try captureGallery(family: "systemSmall", variant: "standByNight")
  }

  @MainActor func testGallery_systemMedium_light() throws {
    try captureGallery(family: "systemMedium", variant: "light")
  }
  @MainActor func testGallery_systemMedium_dark() throws { try captureGallery(family: "systemMedium", variant: "dark") }
  @MainActor func testGallery_systemMedium_tinted() throws {
    try captureGallery(family: "systemMedium", variant: "tinted")
  }
  @MainActor func testGallery_systemMedium_standByNight() throws {
    try captureGallery(family: "systemMedium", variant: "standByNight")
  }

  @MainActor func testGallery_systemLarge_light() throws { try captureGallery(family: "systemLarge", variant: "light") }
  @MainActor func testGallery_systemLarge_dark() throws { try captureGallery(family: "systemLarge", variant: "dark") }
  @MainActor func testGallery_systemLarge_tinted() throws {
    try captureGallery(family: "systemLarge", variant: "tinted")
  }
  @MainActor func testGallery_systemLarge_standByNight() throws {
    try captureGallery(family: "systemLarge", variant: "standByNight")
  }

  @MainActor func testGallery_standBy_light() throws { try captureGallery(family: "standBy", variant: "light") }
  @MainActor func testGallery_standBy_dark() throws { try captureGallery(family: "standBy", variant: "dark") }
  @MainActor func testGallery_standBy_tinted() throws { try captureGallery(family: "standBy", variant: "tinted") }
  @MainActor func testGallery_standBy_standByNight() throws {
    try captureGallery(family: "standBy", variant: "standByNight")
  }

  @MainActor func testGallery_controlLabel_light() throws {
    try captureGallery(family: "controlLabel", variant: "light")
  }
  @MainActor func testGallery_controlLabel_dark() throws { try captureGallery(family: "controlLabel", variant: "dark") }
  @MainActor func testGallery_controlLabel_tinted() throws {
    try captureGallery(family: "controlLabel", variant: "tinted")
  }
  @MainActor func testGallery_controlLabel_standByNight() throws {
    try captureGallery(family: "controlLabel", variant: "standByNight")
  }

  @MainActor func testGallery_accessoryCircular_light() throws {
    try captureGallery(family: "accessoryCircular", variant: "light")
  }
  @MainActor func testGallery_accessoryCircular_dark() throws {
    try captureGallery(family: "accessoryCircular", variant: "dark")
  }
  @MainActor func testGallery_accessoryCircular_tinted() throws {
    try captureGallery(family: "accessoryCircular", variant: "tinted")
  }
  @MainActor func testGallery_accessoryCircular_standByNight() throws {
    try captureGallery(family: "accessoryCircular", variant: "standByNight")
  }

  @MainActor func testGallery_accessoryRectangular_light() throws {
    try captureGallery(family: "accessoryRectangular", variant: "light")
  }
  @MainActor func testGallery_accessoryRectangular_dark() throws {
    try captureGallery(family: "accessoryRectangular", variant: "dark")
  }
  @MainActor func testGallery_accessoryRectangular_tinted() throws {
    try captureGallery(family: "accessoryRectangular", variant: "tinted")
  }
  @MainActor func testGallery_accessoryRectangular_standByNight() throws {
    try captureGallery(family: "accessoryRectangular", variant: "standByNight")
  }

  @MainActor func testGallery_accessoryInline_light() throws {
    try captureGallery(family: "accessoryInline", variant: "light")
  }
  @MainActor func testGallery_accessoryInline_dark() throws {
    try captureGallery(family: "accessoryInline", variant: "dark")
  }
  @MainActor func testGallery_accessoryInline_tinted() throws {
    try captureGallery(family: "accessoryInline", variant: "tinted")
  }
  @MainActor func testGallery_accessoryInline_standByNight() throws {
    try captureGallery(family: "accessoryInline", variant: "standByNight")
  }

  // MARK: Live Activity

  @MainActor func testLiveActivityCoverSheet_firing() async throws { try await captureCoverSheet(.firing) }
  @MainActor func testLiveActivityCoverSheet_acknowledged() async throws { try await captureCoverSheet(.acknowledged) }
  @MainActor func testLiveActivityCoverSheet_silenced() async throws { try await captureCoverSheet(.silenced) }
  @MainActor func testLiveActivityCoverSheet_resolved() async throws { try await captureCoverSheet(.resolved) }
  @MainActor func testLiveActivityCoverSheet_stale() async throws { try await captureCoverSheet(.stale) }

  @MainActor func testLiveActivityIsland_firing() async throws { try await captureIsland(.firing) }
  @MainActor func testLiveActivityIsland_acknowledged() async throws { try await captureIsland(.acknowledged) }
  @MainActor func testLiveActivityIsland_silenced() async throws { try await captureIsland(.silenced) }
  @MainActor func testLiveActivityIsland_stale() async throws { try await captureIsland(.stale) }

  /// The system takes an ended activity out of the Dynamic Island, so the resolved state has no image there.
  @MainActor func testLiveActivityIsland_resolved() async throws {
    let app = try await followAlert()
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(LiveActivityUI.island.waitForExistence(timeout: 10), "no activity in the Dynamic Island")
    app.activate()
    try apply(.resolved, to: app)
    MonitoringUI.expect(app, "glance.follow", timeout: 10)
    XCUIDevice.shared.press(.home)
    XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10), "the app is still in front")
    XCTAssertTrue(LiveActivityUI.island.waitForNonExistence(timeout: 10),
                  "a resolved activity stays in the Dynamic Island: capture it like the other states")
  }

  // MARK: Alert detail write controls

  @MainActor func testDetailWrites_available() async throws {
    let (_, app) = try await openDetail()
    try bring(["glance.write.ack", "glance.write.silence"], app: app)
    try await captureInBoth(app, "detail-writes-available")
  }

  /// The control is pending for at most the write deadline (4 s), too short for two appearances, so each has its own
  /// write.
  @MainActor func testDetailWrites_pending() async throws {
    let (_, app) = try await openDetail(debugWrites: ["available", "latency:4000"])
    let pending = try WriteCopy.english("detail.write.acknowledging")
    for appearance in Self.appearances {
      try await show(appearance.value, in: app)
      try bring(["glance.write.ack", "glance.write.silence"], app: app)
      let ack = app.element("glance.write.ack")
      ack.tap()
      MonitoringUI.expectMatch(ack, NSPredicate(format: "label CONTAINS %@", pending), timeout: 2)
      capture(app, "detail-writes-pending-\(appearance.label)\(sizeSuffix)")
      XCTAssertTrue(ack.label.contains(pending), "the write ended before its image was taken")
      MonitoringUI.expect(app, "glance.write.ack.status", timeout: 15)
    }
  }

  @MainActor func testDetailWrites_applied() async throws {
    let (harness, app) = try await openDetail()
    try bring(["glance.write.ack"], app: app)
    // The reply is held so that the server's new state is in place for the read that follows it.
    try await harness.primary.setWriteLatency(.seconds(2))
    app.element("glance.write.ack").tap()
    let sent = try await harness.waitForRequest(.acknowledge, timeout: 10)
    XCTAssertNotNil(sent, "no acknowledgement was sent")
    try await harness.overrideBody(NotificationActionUITests.acknowledgedAlerts(), for: .alerts)
    MonitoringUI.expectMatch(app.element("glance.write.ack.status"),
                             NSPredicate(format: "label CONTAINS 'Acknowledged by Example Operator'"), timeout: 15)
    try bring(["glance.write.ack.status", "glance.write.removeAck"], app: app)
    try await captureInBoth(app, "detail-writes-applied")
  }

  @MainActor func testDetailWrites_failure() async throws {
    let (harness, app) = try await openDetail()
    try await harness.select(scenario: "failed-alert-not-firing", for: .acknowledge)
    try bring(["glance.write.ack"], app: app)
    app.element("glance.write.ack").tap()
    let copy = try WriteCopy.english("detail.outcome.alertNotFiring")
    MonitoringUI.expectMatch(app.element("glance.write.ack.status"), NSPredicate(format: "label CONTAINS %@", copy),
                             timeout: 15)
    try bring(["glance.write.ack.status", "glance.write.ack.retry"], app: app)
    try await captureInBoth(app, "detail-writes-failure")
  }

  @MainActor func testDetailWrites_notPushServer() async throws {
    // The first mock is the push server and the last one is active.
    let (_, app) = try await openDetail(mocks: 2)
    try bring(["alertDetail.accessory.footnote"], app: app)
    XCTAssertFalse(app.element("glance.write.ack").exists, "Acknowledge is offered on another server")
    try await captureInBoth(app, "detail-writes-not-push-server")
  }

  /// Opens the detail of the acknowledged, silenced alert.
  @MainActor
  private func openAcknowledgedDetail() async throws -> XCUIApplication {
    let fingerprint = "0000000000000003"
    let (harness, app) = try await openDetail()
    try await harness.overrideBody(MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        guard alert["fingerprint"] as? String == fingerprint else { return }
        alert["ack"] = ["at": "2026-01-01T00:01:00.000Z", "by": "Example Operator", "note": NSNull()]
      }
    }, for: .alerts)
    MonitoringUI.back(app)
    try MonitoringScreens.alertDetail(app, fingerprint: fingerprint)
    return app
  }

  @MainActor func testDetailWrites_removeAckDialog() async throws {
    let app = try await openAcknowledgedDetail()
    try bring(["glance.write.removeAck"], app: app)
    app.element("glance.write.removeAck").tap()
    let confirm = app.buttons.matching(identifier: "glance.write.removeAck.confirm").firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no remove-acknowledgement confirmation")
    MonitoringScreens.awaitStableFrame(confirm)
    try await captureInBoth(app, "detail-writes-remove-ack-dialog")
  }

  // MARK: Expire sheet

  @MainActor func testExpireSheet_reasonInvalid() async throws {
    // An expire reason has a maximum but no minimum.
    let app = try await openExpireSheet(reason: String(repeating: "Maintenance finished early. ", count: 18))
    try bring(["glance.expire.validation.rationaleTooLong", "glance.expire.reason"], app: app)
    XCTAssertFalse(app.element("glance.expire.confirm").isEnabled, "a reason that is too long can be submitted")
    try await captureInBoth(app, "expire-sheet-reason-invalid")
  }

  @MainActor func testExpireSheet_reasonValid() async throws {
    let app = try await openExpireSheet(reason: "Maintenance finished early")
    try bring(["glance.expire.reason", "glance.expire.confirm"], app: app)
    XCTAssertTrue(app.element("glance.expire.confirm").isEnabled, "a valid reason cannot be submitted")
    try await captureInBoth(app, "expire-sheet-reason-valid")
  }

  // MARK: Silence form

  @MainActor func testSilenceForm_presets() async throws {
    let app = try await openSilenceForm()
    try await captureInBoth(app, "silence-form-presets")
  }

  @MainActor func testSilenceForm_customEnd() async throws {
    let app = try await openSilenceForm()
    app.element("glance.silenceForm.preset.custom").tap()
    MonitoringUI.expect(app, "glance.silenceForm.customEnd")
    try bring(["glance.silenceForm.customEnd", "glance.silenceForm.endsAt"], app: app)
    try await captureInBoth(app, "silence-form-custom-end")
  }

  /// The host matcher is removed and the severity matcher added.
  @MainActor func testSilenceForm_chipsEdited() async throws {
    let app = try await openSilenceForm()
    try bring(["glance.silenceForm.chip.host.remove"], app: app)
    app.element("glance.silenceForm.chip.host.remove").tap()
    XCTAssertTrue(app.element("glance.silenceForm.chip.host").waitForNonExistence(timeout: 5), "the host chip stayed")
    // The rows below the removed one are still sliding up.
    MonitoringScreens.awaitStableFrame(app.element("glance.silenceForm.addMatcher"))
    try bring(["glance.silenceForm.addMatcher"], app: app)
    app.element("glance.silenceForm.addMatcher").tap()
    let severity = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'severity'")).firstMatch
    XCTAssertTrue(severity.waitForExistence(timeout: 5), "the menu does not offer the severity label")
    severity.tap()
    MonitoringUI.expect(app, "glance.silenceForm.chip.severity")
    try bring(["glance.silenceForm.chip.alertname", "glance.silenceForm.chip.severity"], app: app)
    try await captureInBoth(app, "silence-form-chips-edited")
  }

  @MainActor func testSilenceForm_rationaleInvalid() async throws {
    let app = try await openSilenceForm()
    try typeReason("short", in: app)
    try bring(["glance.silenceForm.rationale", "glance.silenceForm.validation.rationaleTooShort"], app: app)
    XCTAssertFalse(app.element("glance.silenceForm.submit").isEnabled, "a short reason can be submitted")
    try await captureInBoth(app, "silence-form-rationale-invalid")
  }

  @MainActor func testSilenceForm_rationaleValid() async throws {
    let app = try await openSilenceForm()
    try typeReason("Planned maintenance on the host", in: app)
    try bring(["glance.silenceForm.rationale", "glance.silenceForm.rationaleCount"], app: app)
    XCTAssertTrue(app.element("glance.silenceForm.submit").isEnabled, "a valid reason cannot be submitted")
    try await captureInBoth(app, "silence-form-rationale-valid")
  }

  // MARK: Action notices

  @MainActor func testNotice_acknowledged() async throws {
    try await captureNotice("acknowledged", title: NotificationsUI.firingCriticalTitle,
                            body: "notification.notice.appliedAcknowledged")
  }

  @MainActor func testNotice_silenced() async throws {
    try await captureNotice("silenced", action: "PULSE_SILENCE_1H", text: "Planned maintenance on the host",
                            title: NotificationsUI.firingCriticalTitle, body: "notification.notice.appliedSilenced %@")
  }

  @MainActor func testNotice_refused() async throws {
    try await captureNotice("refused", debugWrites: ["denied:device-unrecognised"],
                            title: try failureTitle("acknowledge"), body: "detail.denial.deviceUnrecognised %@")
  }

  @MainActor func testNotice_unreachable() async throws {
    // The reply is held for 3 s, inside the 4 s write deadline, and the connection is cut meanwhile.
    try await captureNotice("unreachable", debugWrites: ["available", "latency:3000"], disconnects: true,
                            title: try failureTitle("acknowledge"), body: "detail.outcome.unreachable %@")
  }

  @MainActor func testNotice_timedOut() async throws {
    try await captureNotice("timed-out", debugWrites: ["available", "latency:6000"],
                            title: try failureTitle("acknowledge"), body: "detail.outcome.timedOut")
  }

  @MainActor func testNotice_rationaleRule() async throws {
    try await captureNotice("rationale-rule", action: "PULSE_SILENCE_1H", text: "short",
                            title: try failureTitle("silence1h"), body: "detail.validation.rationaleTooShort")
  }

  // MARK: Helpers

  private static let appearances: [(value: XCUIDevice.Appearance, label: String)] = [(.light, "light"), (.dark, "dark")]

  /// The end of an image name at the run's text size.
  private var sizeSuffix: String { configuration().contentSize == .ax5 ? "-ax5" : "" }

  /// Opens a firing alert's detail with the first mock paired as the push server.
  @MainActor
  private func openDetail(mocks: Int = 1,
                          debugWrites: [String] = ["available"]) async throws -> (MockHarness, XCUIApplication) {
    try matchTextSize()
    executionTimeAllowance = 240
    let harness = try await MockHarness.start(
      self, count: mocks, configuration: .init(controlRoutes: true, pushCapability: true, writes: .available))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await MonitoringUI.launchLive(harness) {
      LiveActivityUI.configure(&$0)
      $0.debugWrites = debugWrites
      $0.contentSize = configuration().contentSize
    }
    try MonitoringScreens.alertDetail(app, fingerprint: NotificationsUI.firingCriticalFingerprint)
    return (harness, app)
  }

  @MainActor
  private func openSilenceForm() async throws -> XCUIApplication {
    let (_, app) = try await openDetail()
    try bring(["glance.write.silence"], app: app)
    app.element("glance.write.silence").tap()
    MonitoringScreens.awaitStableFrame(MonitoringUI.expect(app, "glance.silenceForm.cancel"))
    return app
  }

  @MainActor
  private func openExpireSheet(reason: String) async throws -> XCUIApplication {
    let app = try await openAcknowledgedDetail()
    try bring(["glance.write.expire.0"], app: app)
    app.element("glance.write.expire.0").tap()
    MonitoringScreens.awaitStableFrame(MonitoringUI.expect(app, "glance.expire.cancel"))
    try typeReason(reason, in: app, field: "glance.expire.reason")
    return app
  }

  /// Types the reason, then hides the keyboard by dragging the form down into it.
  @MainActor
  private func typeReason(_ text: String, in app: XCUIApplication,
                          field id: String = "glance.silenceForm.rationale") throws {
    try bring([id], app: app)
    let field = app.element(id)
    field.tap()
    field.typeText(text)
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "no keyboard")
    let start = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: 8, dy: keyboard.frame.minY - 80))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 400)))
    XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "the keyboard stayed")
  }

  /// Scrolls until every one of `ids` is wholly between the bars. A lazy list has no element for a row far off screen,
  /// so while one is missing this looks further down. At AX5 they can be taller together than the space between the
  /// bars: then the last ones are left out, so name the most important first.
  @MainActor
  private func bring(_ ids: [String], app: XCUIApplication) throws {
    let isForm = app.element("glance.silenceForm.cancel").exists || app.element("glance.expire.cancel").exists
    let bars = app.navigationBars.allElementsBoundByIndex.map(\.frame.maxY)
      // The shell's own bar, which lies over a detail.
      + (isForm ? [] : app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Active server'"))
        .allElementsBoundByIndex.map(\.frame.maxY))
    let top = try XCTUnwrap(bars.max(), "no navigation bar")
    let bottom = isForm ? app.frame.maxY - 34 : app.tabBars.firstMatch.frame.minY
    let area = CGRect(x: app.frame.minX, y: top, width: app.frame.width, height: bottom - top)
    var ids = ids
    var frames: [CGRect] = []
    for _ in 1...20 {
      let elements = ids.map { app.element($0) }
      guard elements.allSatisfy(\.exists) else {
        WidgetGalleryUI.drag(by: area.height * 0.7, in: area, app: app)
        continue
      }
      frames = elements.map(\.frame)
      if frames.allSatisfy(area.contains) { return }
      let all = frames.reduce(frames[0]) { $0.union($1) }
      if all.height > area.height, ids.count > 1 {
        ids.removeLast()
        continue
      }
      WidgetGalleryUI.drag(by: all.midY - area.midY, in: area, app: app)
    }
    XCTFail("\(ids) were never wholly on screen together: \(frames), area \(area)")
  }

  /// Sets the device appearance and waits until the running app draws it.
  @MainActor
  private func show(_ appearance: XCUIDevice.Appearance, in app: XCUIApplication) async throws {
    XCUIDevice.shared.appearance = appearance
    let deadline = ContinuousClock.now + .seconds(15)
    while WidgetGalleryUI.drawsDark(app) != (appearance == .dark) {
      guard ContinuousClock.now < deadline else { return XCTFail("the app does not draw the device's appearance") }
      try await Task.sleep(for: .milliseconds(300))
    }
    // The change is a cross-fade.
    try await Task.sleep(for: .milliseconds(700))
  }

  /// Attaches the app's screen in light and in dark.
  @MainActor
  private func captureInBoth(_ app: XCUIApplication, _ name: String) async throws {
    for appearance in Self.appearances {
      try await show(appearance.value, in: app)
      capture(app, "\(name)-\(appearance.label)\(sizeSuffix)")
    }
  }

  /// How Springboard reads the title and subtitle of a failed action's notice.
  private func failureTitle(_ action: String) throws -> String {
    "\(NotificationsUI.firingCriticalTitle), \(try WriteCopy.english("notification.action.\(action)"))"
  }

  /// Launches with a notification action delivered on the critical fixture, and attaches Notification Center in light
  /// and in dark once it lists the notice with `title` and the catalog text `body`.
  @MainActor
  private func captureNotice(_ state: String, action: String = "PULSE_ACK", text: String? = nil,
                             debugWrites: [String] = ["available"], disconnects: Bool = false,
                             title: String, body: String) async throws {
    try matchTextSize()
    executionTimeAllowance = 240
    // Notification Center persists across tests and launches.
    NotificationsUI.clearDelivered(XCUIApplication())
    let harness = try await MockHarness.start(
      self, configuration: .init(controlRoutes: true, pushCapability: true, writes: .available))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let cut = disconnects ? harness.disconnect(on: .acknowledge) : nil
    var config = configuration()
    config.mockServers = harness.mocks.map(\.baseURL)
    LiveActivityUI.configure(&config)
    config.debugWrites = debugWrites
    config.injectAction = (fixture: "firing-critical", action: action, text: text)
    AppLauncher.launch(config)
    NotificationsUI.allowIfPrompted(timeout: 5)
    if let cut {
      let wasSent = try await cut.value
      XCTAssertTrue(wasSent, "the action sent nothing")
    }

    // The silenced notice ends in a time, which is left out of the match.
    let server = body.hasPrefix("notification.") ? "" : try XCTUnwrap(harness.primary.baseURL.host())
    let notice = NotificationsUI.notificationCells(titled: title)
      .matching(NSPredicate(format: "label CONTAINS %@", try WriteCopy.english(body, server))).firstMatch
    let banner = NotificationsUI.springboard.descendants(matching: .any)["NotificationShortLookView"]
    let deadline = Date.now.addingTimeInterval(45)
    repeat {
      NotificationsUI.closeNotificationCenter()
      // The swipe that opens Notification Center would expand a banner that is still on screen.
      if banner.waitForExistence(timeout: 2) { _ = banner.waitForNonExistence(timeout: 12) }
      NotificationsUI.openNotificationCenter()
    } while !notice.waitForExistence(timeout: 3) && Date.now < deadline
    let listed = NotificationsUI.pulseCells.allElementsBoundByIndex.map(\.label)
    XCTAssertTrue(notice.exists, "no notice '\(title)' in Notification Center, which lists \(listed)")
    NotificationsUI.reveal(notice)

    for appearance in Self.appearances {
      XCUIDevice.shared.appearance = appearance.value
      try await Task.sleep(for: .seconds(2))
      XCTAssertTrue(notice.isHittable, "the notice is not on screen")
      captureScreen("notice-\(state)-\(appearance.label)\(sizeSuffix)")
    }
    NotificationsUI.closeNotificationCenter()
  }

  /// Sets the system's own text size, which Springboard follows, to the run's. The device's appearance and text size
  /// are restored after the test.
  @MainActor
  private func matchTextSize() throws {
    let appearance = XCUIDevice.shared.appearance
    let textSize = try LiveActivityUI.systemTextSize
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.appearance = appearance
      try LiveActivityUI.setSystemTextSize(textSize)
    }
    let category: UIContentSizeCategory
      = configuration().contentSize == .ax5 ? .accessibilityExtraExtraExtraLarge : .large
    try LiveActivityUI.setSystemTextSize(category.rawValue)
  }

  /// The Live Activity's states. Every one but `stale` is applied as just pushed.
  private enum ActivityState: String {
    case firing, acknowledged, silenced, resolved, stale

    /// The contract fixture's `event` and `status`.
    var fixture: (event: String, status: String) {
      switch self {
      case .firing, .stale: ("update", "firing")
      case .acknowledged: ("update", "acknowledged")
      case .silenced: ("update", "silenced")
      case .resolved: ("end", "resolved")
      }
    }

    /// Part of the activity's label that names this state.
    var text: String {
      switch self {
      case .firing: "firing since"
      case .acknowledged: "Acknowledged"
      case .silenced: "Silenced"
      case .resolved: "Resolved"
      case .stale: "Not current"
      }
    }
  }

  @MainActor
  private func captureCoverSheet(_ state: ActivityState) async throws {
    try await captureLiveActivity(state) { _, suffix in
      LiveActivityUI.showCoverSheet()
      LiveActivityUI.allowIfPrompted()
      LiveActivityUI.expectActivity([LiveActivityUI.fixtureAlertName, state.text])
      XCTAssertEqual(LiveActivityUI.activity(["Not current"]).exists, state == .stale)
      MonitoringScreens.awaitStableFrame(LiveActivityUI.activities.firstMatch)
      captureScreen("liveactivity-coversheet-\(suffix)")
      NotificationsUI.closeNotificationCenter()
    }
  }

  @MainActor
  private func captureIsland(_ state: ActivityState) async throws {
    try await captureLiveActivity(state) { app, suffix in
      XCUIDevice.shared.press(.home)
      // Compact shows the severity while firing, and otherwise the state.
      expectIsland([state == .firing ? "Critical" : state.text])
      captureScreen("liveactivity-island-compact-\(suffix)")
      LiveActivityUI.expandIsland(app)
      expectIsland([LiveActivityUI.fixtureAlertName, state.text])
      captureScreen("liveactivity-island-expanded-\(suffix)")
    }
  }

  /// Waits until the Island draws every one of `texts` (an update shows a moment after the app applies it) and has stopped
  /// moving. Each text is looked up in the parts of the Island: Springboard can leave the combined label of the
  /// whole at the previous content.
  @MainActor
  private func expectIsland(_ texts: [String]) {
    for text in texts {
      let part = LiveActivityUI.island.descendants(matching: .any)
        .matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
      XCTAssertTrue(part.waitForExistence(timeout: 10), "the Dynamic Island does not read \(text)")
    }
    MonitoringScreens.awaitStableFrame(LiveActivityUI.island)
  }

  /// Follows a firing alert, brings its activity to `state`, and calls `shoot` in light and in dark with the end of the
  /// image names. The app is in front before each call.
  @MainActor
  private func captureLiveActivity(_ state: ActivityState,
                                   _ shoot: (XCUIApplication, String) throws -> Void) async throws {
    let app = try await followAlert()
    try apply(state, to: app)
    for appearance in Self.appearances {
      XCUIDevice.shared.appearance = appearance.value
      try shoot(app, "\(state.rawValue)-\(appearance.label)\(sizeSuffix)")
      app.activate()
    }
  }

  @MainActor
  private func apply(_ state: ActivityState, to app: XCUIApplication) throws {
    let fixture = state.fixture
    try LiveActivityUI.apply(event: fixture.event, status: fixture.status, isCurrent: state != .stale, to: app)
  }

  /// Launches at the run's text size and follows a firing alert.
  @MainActor
  private func followAlert() async throws -> XCUIApplication {
    executionTimeAllowance = 300
    try matchTextSize()
    let contentSize = configuration().contentSize
    let harness = try await LiveActivityUI.start(self)
    let app = try await MonitoringUI.launchLive(harness) {
      LiveActivityUI.configure(&$0)
      $0.contentSize = contentSize
    }
    LiveActivityUI.clearEarlierActivities(app)
    let alert = NotificationsUI.firingCriticalFingerprint
    let name = try XCTUnwrap(LiveActivityUI.alertNames()[alert])
    try LiveActivityUI.followVisibly(alert, name: name, in: app) {
      MonitoringUI.reveal(app, "glance.unfollow").tap()
    }
    return app
  }

  /// Attaches a screenshot of the whole screen named `name`, kept even when the test passes: the app's own does not
  /// include what Springboard draws.
  @MainActor
  private func captureScreen(_ name: String) {
    let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }

  /// Shows `family` in `variant` and attaches one image of every state's cell.
  ///
  /// A cell's background is translucent, so the device appearance has to match the variant (light for `light`, dark for
  /// the others), whatever appearance the run was started in. It is restored afterwards.
  @MainActor
  private func captureGallery(family: String, variant: String) throws {
    executionTimeAllowance = 300
    let appearance = XCUIDevice.shared.appearance
    addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
    let isDark = variant != "light"
    XCUIDevice.shared.appearance = isDark ? .dark : .light

    let config = configuration()
    let app = WidgetGalleryUI.launch(config, dark: isDark)
    WidgetGalleryUI.select(family: family, variant: variant, app: app)

    var captured: [String] = []
    for state in WidgetGalleryUITests.states {
      let id = WidgetGalleryUI.cellID(family, state, variant)
      XCTAssertTrue(try scrollIntoView(state, family, variant, app: app), "\(id) was never wholly on screen")
      captureElement(app.element(id), "gallery-\(family)-\(state)-\(variant)\(sizeSuffix)")
      captured.append(state)
    }
    XCTAssertEqual(captured.count, 11, "not every gallery state was captured: \(captured)")
  }

  /// Scrolls the gallery column until the state's cell is wholly on screen, and returns whether it is.
  @MainActor
  private func scrollIntoView(_ state: String, _ family: String, _ variant: String,
                              app: XCUIApplication) throws -> Bool {
    let viewport = WidgetGalleryUI.viewport(app)
    for _ in 1...15 {
      guard let frame = try WidgetGalleryUI.cellFrames(family, variant, app: app)[state] else { return false }
      if viewport.contains(frame) { return true }
      WidgetGalleryUI.drag(by: frame.midY - viewport.midY, in: viewport, app: app)
    }
    return false
  }

  /// Attaches a screenshot of `element` alone named `name`, kept even when the test passes. Fails when the image is not
  /// the element's whole size.
  @MainActor
  private func captureElement(_ element: XCUIElement, _ name: String) {
    let screenshot = element.screenshot()
    let expected = element.frame.size
    let size = screenshot.image.size
    XCTAssertTrue(abs(size.width - expected.width) <= 1 && abs(size.height - expected.height) <= 1,
                  "\(name) is \(size), not the element's \(expected)")
    let shot = XCTAttachment(screenshot: screenshot)
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
