import PulseKit
import PulseMock
import UIKit
import XCTest

/// Runs the system accessibility audit on the glance surfaces, each at the default text size and at AX5, in light and
/// in dark:
///
/// - the Debug widget gallery, the audit host for the widget views: one test per gallery family (the Control Center
///   label is the `controlLabel` family);
/// - the write controls in alert detail, on a firing alert and on an acknowledged, silenced one;
/// - the dialog that confirms removing an acknowledgement, and the sheet that expires a silence, with a valid reason
///   and with one that is too long;
/// - the silence form, with a preset, with a custom end and an edited chip, and with a reason that is too short;
/// - the "Switched to" banner after a widget tap;
/// - the Follow control before and after following, and the dialog a fourth follow opens;
/// - the Glance group in Diagnostics;
/// - the Live Activity on the cover sheet and in the expanded Dynamic Island, audited in Springboard, which draws them.
///
/// One audit judges only what is on screen, so each test scrolls until everything it names was audited while wholly
/// visible.
///
/// The audit follows the rules of `AccessibilityAuditTests`: the Dynamic Type probe is skipped because the text size is
/// pinned by launch argument, and the clipping check is skipped at the default size because the AX5 audit checks the
/// largest size directly. Accepted issues come only from `AuditAllowlist`.
@MainActor
final class GlanceAccessibilityTests: XCTestCase {
  private var appearanceBefore: XCUIDevice.Appearance?
  private var systemTextSizeBefore: String?

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 600
  }

  override func tearDown() async throws {
    if let appearanceBefore { XCUIDevice.shared.appearance = appearanceBefore }
    appearanceBefore = nil
    if let systemTextSizeBefore { try LiveActivityUI.setSystemTextSize(systemTextSizeBefore) }
    systemTextSizeBefore = nil
  }

  // MARK: Widget gallery

  func testGallery_systemSmall() throws { try auditGallery("systemSmall") }
  func testGallery_systemMedium() throws { try auditGallery("systemMedium") }
  func testGallery_systemLarge() throws { try auditGallery("systemLarge") }
  func testGallery_accessoryCircular() throws { try auditGallery("accessoryCircular") }
  func testGallery_accessoryRectangular() throws { try auditGallery("accessoryRectangular") }
  func testGallery_accessoryInline() throws { try auditGallery("accessoryInline") }
  func testGallery_standBy() throws { try auditGallery("standBy") }
  func testGallery_controlLabel() throws { try auditGallery("controlLabel") }

  /// Audits `family` at both text sizes in light and dark, then fails once with every issue of the four audits.
  private func auditGallery(_ family: String) throws {
    var found: [String] = []
    for size in [LaunchConfiguration.ContentSize.standard, .ax5] {
      for (variant, appearance) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
        // Set before the launch: a running app can take a long time to redraw in a new device appearance.
        useAppearance(appearance)
        let app = WidgetGalleryUI.launch(LaunchConfiguration(contentSize: size), dark: appearance == .dark)
        WidgetGalleryUI.select(family: family, variant: variant, app: app)
        if family == "systemSmall" { assertAgeAndStaleness(variant: variant, app: app) }
        found += try auditEveryState(family, variant: variant, size: size, app: app)
      }
    }
    XCTAssertTrue(found.isEmpty, "\(found.count) audit issue(s):\n" + found.joined(separator: "\n"))
  }

  /// VoiceOver must read how old the data is, and that it is stale when it is.
  private func assertAgeAndStaleness(variant: String, app: XCUIApplication) {
    let stale = cell("systemSmall", "stale", variant, app: app).label
    XCTAssertTrue(stale.contains("Stale"), "the stale cell does not say it is stale: \(stale)")
    XCTAssertTrue(stale.contains("45 minutes ago"), "the stale cell does not read its age: \(stale)")
    let current = cell("systemSmall", "currentFiring", variant, app: app).label
    XCTAssertTrue(current.contains("Data from now"), "the current cell does not read its age: \(current)")
    XCTAssertFalse(current.contains("Stale"), "the current cell reads as stale: \(current)")
  }

  /// Audits the gallery column page by page until every state's cell was wholly on screen in one of the audits, and
  /// returns the issues. An issue inside a cell that is cut off by the edge of the column is left to the page that
  /// shows the cell whole, so no cell goes unaudited and none is judged by its visible part.
  private func auditEveryState(_ family: String, variant: String, size: LaunchConfiguration.ContentSize,
                               app: XCUIApplication) throws -> [String] {
    let viewport = WidgetGalleryUI.viewport(app)
    var pending = WidgetGalleryUITests.states
    var found: [String] = []
    for page in 1...40 where !pending.isEmpty {
      let frames = try WidgetGalleryUI.cellFrames(family, variant, app: app)
      // A tall cell also has to be about centred, which puts its neighbours off screen.
      let whole = frames.filter {
        viewport.contains($0.value) && ($0.value.height < 300 || abs($0.value.midY - viewport.midY) < 100)
      }
      if !whole.keys.allSatisfy({ !pending.contains($0) }) {
        found += try audit(app, name: "gallery \(family) \(variant) \(size) page \(page)", contentSize: size,
                           cells: frames.map { (WidgetGalleryUI.cellID(family, $0.key, variant), $0.value) }, viewport: viewport)
        pending.removeAll { whole[$0] != nil }
      }
      guard let next = pending.first, let frame = frames[next] else { continue }
      // Bring the next cell near the top, or a tall one to the middle.
      let top = viewport.minY + (frame.height > 300 ? (viewport.height - frame.height) / 2 : 12)
      WidgetGalleryUI.drag(by: frame.minY - top, in: viewport, app: app)
    }
    XCTAssertTrue(pending.isEmpty, "\(family) \(variant) \(size): never wholly on screen: \(pending)")
    return found
  }

  // MARK: Write controls

  /// The write controls of a firing alert (Acknowledge with its note field, and Silence), then of an acknowledged and
  /// silenced one (Remove acknowledgement and Expire).
  func testAlertDetailWriteControls() async throws {
    executionTimeAllowance = 900
    let harness = try await startPushServer()
    try await harness.overrideBody(Self.acknowledgedAlerts(), for: .alerts)
    try await inEveryConfiguration { size, appearance in
      let app = try await launchPushServer(harness, size, appearance)
      let name = Self.name(size, appearance)

      try MonitoringScreens.alertDetail(app, fingerprint: Self.firingAlert)
      var found = try auditShowing(["glance.write.ack", "glance.write.ack.noteToggle", "glance.write.silence"],
                                   app: app, name: "firing alert \(name)", contentSize: size)
      app.element("glance.write.ack.noteToggle").tap()
      found += try auditShowing(["glance.write.ack.note", "glance.write.ack.noteCount"],
                                app: app, name: "acknowledge note \(name)", contentSize: size)

      // Back first: a detail opened over another one keeps its scroll position.
      MonitoringUI.back(app)
      try MonitoringScreens.alertDetail(app, fingerprint: Self.silencedAlert)
      found += try auditShowing(["glance.write.removeAck", "glance.write.expire.0"],
                                app: app, name: "acknowledged alert \(name)", contentSize: size)
      return found
    }
  }

  /// The alerts with the silenced one also acknowledged.
  private static func acknowledgedAlerts() throws -> Data {
    try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        guard alert["fingerprint"] as? String == silencedAlert else { return }
        alert["ack"] = ["at": "2026-01-01T00:01:00.000Z", "by": "Example Operator", "note": NSNull()]
      }
    }
  }

  /// The dialog that confirms removing an acknowledgement. As in `testStopFollowingDialog`, the check for text missing
  /// from the hierarchy is left out and the dialog's own texts are looked up instead.
  func testRemoveAckConfirmation() async throws {
    executionTimeAllowance = 900
    let harness = try await startPushServer()
    try await harness.overrideBody(Self.acknowledgedAlerts(), for: .alerts)
    let texts = try ["detail.write.removeAckTitle", "detail.write.removeAckMessage"].map { try WriteCopy.english($0) }
    let cancel = try WriteCopy.english("detail.write.cancel")
    try await inEveryConfiguration { size, appearance in
      let app = try await launchPushServer(harness, size, appearance)
      try MonitoringScreens.alertDetail(app, fingerprint: Self.silencedAlert)
      try bring("glance.write.removeAck", app: app).tap()
      let confirm = app.buttons.matching(identifier: "glance.write.removeAck.confirm").firstMatch
      XCTAssertTrue(confirm.waitForExistence(timeout: 10), "no remove-acknowledgement confirmation")
      MonitoringScreens.awaitStableFrame(confirm)

      var found: [String] = []
      for types in auditPasses(size) {
        for text in texts { XCTAssertTrue(app.staticTexts[text].firstMatch.exists, "the dialog lacks '\(text)'") }
        XCTAssertTrue(app.alerts.buttons[cancel].firstMatch.exists, "the dialog has no Cancel")
        found += try auditPass(app, types: types.subtracting(.elementDetection),
                               name: "remove acknowledgement \(Self.name(size, appearance))")
      }
      XCTAssertTrue(confirm.exists, "the dialog closed during the audit")
      app.alerts.buttons[cancel].firstMatch.tap()
      return found
    }
  }

  /// The sheet that expires a silence, with a valid reason, then with one that is too long (it has no minimum).
  func testExpireSheet() async throws {
    executionTimeAllowance = 900
    let harness = try await startPushServer()
    try await inEveryConfiguration { size, appearance in
      let app = try await launchPushServer(harness, size, appearance)
      let name = Self.name(size, appearance)
      try MonitoringScreens.alertDetail(app, fingerprint: Self.silencedAlert)
      try bring("glance.write.expire.0", app: app).tap()
      MonitoringScreens.awaitStableFrame(MonitoringUI.expect(app, "glance.expire.cancel"))

      let reason = try bring("glance.expire.reason", app: app)
      reason.tap()
      reason.typeText("Work on the host is finished. ")
      hideKeyboard(app)
      var found = try auditShowing(["glance.expire.reason", "glance.expire.confirm"],
                                   app: app, name: "expire valid reason \(name)", contentSize: size)
      XCTAssertTrue(app.element("glance.expire.confirm").isEnabled, "a valid reason cannot be submitted")

      try bring("glance.expire.reason", app: app).tap()
      reason.typeText(String(repeating: "Work on the host is finished. ", count: 17))
      hideKeyboard(app)
      found += try auditShowing(["glance.expire.reason", "glance.expire.validation.rationaleTooLong",
                                 "glance.expire.confirm"],
                                app: app, name: "expire long reason \(name)", contentSize: size)
      XCTAssertFalse(app.element("glance.expire.confirm").isEnabled, "a reason that is too long can be submitted")
      return found
    }
  }

  // MARK: Silence form

  /// With a preset, with a custom end and a matcher removed, and with a reason that is too short. The clipping check
  /// changes the text size while the form is open, so this also proves that such a change does not close the form.
  func testSilenceForm() async throws {
    executionTimeAllowance = 900
    let harness = try await startPushServer()
    try await inEveryConfiguration { size, appearance in
      let app = try await launchPushServer(harness, size, appearance)
      let name = Self.name(size, appearance)
      try MonitoringScreens.alertDetail(app, fingerprint: Self.firingAlert)
      try bring("glance.write.silence", app: app).tap()
      let cancel = MonitoringUI.expect(app, "glance.silenceForm.cancel")
      MonitoringScreens.awaitStableFrame(cancel)
      var found = try auditShowing(["glance.silenceForm.preset.1h", "glance.silenceForm.endsAt",
                                    "glance.silenceForm.chip.alertname", "glance.silenceForm.chip.host", "glance.silenceForm.addMatcher",
                                    "glance.silenceForm.rationale", "glance.silenceForm.rationaleCount"],
                                   app: app, name: "silence form presets \(name)", contentSize: size)

      try bring("glance.silenceForm.preset.custom", app: app).tap()
      MonitoringUI.expect(app, "glance.silenceForm.customEnd")
      try bring("glance.silenceForm.chip.host.remove", app: app).tap()
      XCTAssertTrue(app.element("glance.silenceForm.chip.host").waitForNonExistence(timeout: 5),
                    "the host chip was not removed")
      found += try auditShowing(["glance.silenceForm.customEnd", "glance.silenceForm.chip.alertname",
                                 "glance.silenceForm.addMatcher"],
                                app: app, name: "silence form custom end \(name)", contentSize: size)

      let reason = try bring("glance.silenceForm.rationale", app: app)
      reason.tap()
      reason.typeText("short")
      hideKeyboard(app)
      found += try auditShowing(["glance.silenceForm.rationale", "glance.silenceForm.validation.rationaleTooShort"],
                                app: app, name: "silence form short reason \(name)", contentSize: size)
      return found
    }
  }

  // MARK: Switched-to banner

  /// The banner lasts four seconds, less than a whole audit, so it is shown once per group of audit types by switching
  /// back and forth between two servers. A group counts only when the banner was still there once
  /// the audit had judged the screen.
  func testSwitchedToBanner() async throws {
    let harness = try await MockHarness.start(self, count: 2)
    try await inEveryConfiguration { size, appearance in
      let app = try await launchLive(harness, size, appearance)
      let servers = try harness.mocks.map { try MonitoringUI.serverParam(app, port: $0.baseURL.mockPort) }
      // `XCUIApplication.open(_:)` relaunches the app: a reset would save the servers again under new ids.
      app.launchArguments.removeAll { $0 == LaunchConfiguration.Flag.resetState }

      let route = { (server: String) in "alert?fp=\(Self.firingAlert)&\(server)&via=glance" }
      let banner = app.element(Identifiers.switchBanner)

      // The last mock is active after a launch, so the first switch goes to the first one. Its banner is only read and
      // measured: that takes too long to leave time for an audit.
      try MonitoringUI.open(app, route(servers[0]))
      MonitoringUI.expect(app, Identifiers.switchBanner, timeout: 20)
      let covers = try coverage(app)
      XCTAssertTrue(covers.bannerLabel?.contains("Switched to") == true,
                    "the switch banner reads '\(covers.bannerLabel ?? "nothing")'")

      var found: [String] = []
      var next = 1
      for types in auditPasses(size, separatingContrast: true) {
        var issues: [String]?
        for _ in 1...3 where issues == nil {
          XCTAssertTrue(banner.waitForNonExistence(timeout: 10), "the banner stayed")
          try MonitoringUI.deliver(app, route(servers[next % 2]))
          next += 1
          // This looks about once a second, which also lets the detail finish sliding in before the audit.
          MonitoringUI.expect(app, Identifiers.switchBanner, timeout: 20)
          var outlasted = false
          let result = try auditPass(app, types: types, name: "banner \(Self.name(size, appearance))", covers: covers) {
            outlasted = banner.exists
          }
          if outlasted { issues = result }
        }
        found += try XCTUnwrap(issues, "the banner never outlasted the audit of \(types)")
      }
      return found
    }
  }

  // MARK: Follow

  /// Follow, then Following with Unfollow.
  func testFollowButton() async throws {
    executionTimeAllowance = 900
    let harness = try await LiveActivityUI.start(self)
    try await inEveryConfiguration { size, appearance in
      let app = try await launchPushServer(harness, size, appearance)
      let name = Self.name(size, appearance)
      try MonitoringScreens.alertDetail(app, fingerprint: Self.firingAlert)
      let reopen = {
        MonitoringUI.back(app)
        try MonitoringScreens.alertDetail(app, fingerprint: Self.firingAlert)
      }
      var found = try auditShowing(["glance.follow"], app: app, name: "follow \(name)", contentSize: size,
                                   reopen: reopen)
      try bring("glance.follow", app: app).tap()
      MonitoringUI.expect(app, "glance.following", timeout: 15)
      found += try auditShowing(["glance.following", "glance.unfollow"],
                                app: app, name: "following \(name)", contentSize: size, reopen: reopen)
      return found
    }
  }

  /// The dialog that asks which alert to stop following. The clipping check changes the text size while it is open, so
  /// this also proves that such a change does not close it.
  ///
  /// The check for text missing from the hierarchy is left out: it reports, without an element, the text of the screen
  /// behind the dialog, which a modal dialog hides from assistive technology. The dialog's own texts are looked up
  /// one by one instead.
  func testStopFollowingDialog() async throws {
    executionTimeAllowance = 900
    let harness = try await LiveActivityUI.start(self, alerts: LiveActivityUI.allFiring())
    let fingerprints = try MonitoringUI.typicalAlertFingerprints()
    let texts = try ["liveActivity.picker.title", "liveActivity.picker.message"].map { try WriteCopy.english($0) }
    let cancel = try WriteCopy.english("detail.write.cancel")
    try await inEveryConfiguration { size, appearance in
      let app = try await launchPushServer(harness, size, appearance)
      for fingerprint in fingerprints.prefix(3) { try LiveActivityUI.follow(fingerprint, in: app) }
      try LiveActivityUI.tapFollow(fingerprints[3], in: app)
      let row = LiveActivityUI.pickerRow(app, fingerprints[0])
      XCTAssertTrue(row.waitForExistence(timeout: 10), "the stop-following dialog did not open")
      MonitoringScreens.awaitStableFrame(row)

      var found: [String] = []
      for types in auditPasses(size) {
        for text in texts { XCTAssertTrue(app.staticTexts[text].firstMatch.exists, "the dialog lacks '\(text)'") }
        XCTAssertTrue(app.alerts.buttons[cancel].firstMatch.exists, "the dialog has no Cancel")
        for fingerprint in fingerprints.prefix(3) {
          XCTAssertTrue(LiveActivityUI.pickerRow(app, fingerprint).exists, "the dialog does not list \(fingerprint)")
        }
        found += try auditPass(app, types: types.subtracting(.elementDetection),
                               name: "stop following \(Self.name(size, appearance))")
      }
      XCTAssertTrue(row.exists, "the dialog closed during the audit")
      try LiveActivityUI.cancelPicker(app)
      return found
    }
  }

  // MARK: Diagnostics

  /// The Glance group on a push server with writes, after a follow so that it also lists one.
  func testDiagnosticsGlanceGroup() async throws {
    executionTimeAllowance = 900
    // A widget row below the follow's: the list's last row cannot be scrolled clear of the tab bar's fade at AX5.
    try GlanceGroupSeed.writeHomeRecord(after: self)
    let harness = try await LiveActivityUI.start(self)
    try await inEveryConfiguration { size, appearance in
      let app = try await launchPushServer(harness, size, appearance)
      try LiveActivityUI.follow(Self.firingAlert, in: app)
      try MonitoringUI.openDiagnosticsReadFailures(app)
      try bring(Identifiers.diagnosticsGlanceHeader, app: app)
      let server = MonitoringUI.elements(app, prefix: Identifiers.diagnosticsGlanceServerPrefix).firstMatch
      XCTAssertTrue(server.waitForExistence(timeout: 5), "the Glance group has no server row")
      return try auditShowing([Identifiers.diagnosticsGlanceHeader, server.identifier,
                               Identifiers.diagnosticsGlanceLastWrite,
                               Identifiers.diagnosticsGlanceFollow(Self.firingAlert)],
                              app: app, name: "diagnostics \(Self.name(size, appearance))", contentSize: size)
    }
  }

  // MARK: Live Activity

  func testLiveActivityCoverSheet() async throws {
    try await auditLiveActivity { _, texts in
      LiveActivityUI.showCoverSheet()
      LiveActivityUI.expectActivity(texts)
      return LiveActivityUI.activities.firstMatch
    }
  }

  func testLiveActivityIsland() async throws {
    try await auditLiveActivity { app, texts in
      LiveActivityUI.expandIsland(app)
      let island = LiveActivityUI.island
      for text in texts {
        XCTAssertTrue(island.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text))
          .firstMatch.exists, "the Island does not read \(text)")
      }
      // The system cuts the Island off here. The hierarchy still lists what is cut off, and the audit does not
      // report it.
      XCTAssertLessThanOrEqual(island.frame.height, 160.5, "the Island is taller than the system shows")
      return island
    }
  }

  /// Follows an alert and audits its activity while current and once stale, in Springboard, with the system's text size
  /// and appearance set to each configuration. `show` brings the activity on screen, checks that it reads the
  /// texts it is given and returns its element.
  private func auditLiveActivity(_ show: (XCUIApplication, [String]) throws -> XCUIElement) async throws {
    executionTimeAllowance = 900
    systemTextSizeBefore = try LiveActivityUI.systemTextSize
    let harness = try await LiveActivityUI.start(self)
    let firing = try XCTUnwrap(LiveActivityUI.alertNames()[Self.firingAlert])
    try await inEveryConfiguration { size, appearance in
      let category: UIContentSizeCategory = size == .ax5 ? .accessibilityExtraExtraExtraLarge : .large
      try LiveActivityUI.setSystemTextSize(category.rawValue)
      let app = try await launchPushServer(harness, size, appearance)
      LiveActivityUI.clearEarlierActivities(app)
      try LiveActivityUI.followVisibly(Self.firingAlert, name: firing, in: app) {
        try bring("glance.unfollow", app: app).tap()
      }

      var found: [String] = []
      for (texts, isStale) in [([firing], false), ([LiveActivityUI.fixtureAlertName, "Not current"], true)] {
        if isStale { try LiveActivityUI.apply(event: "update", status: "firing", to: app) }
        let activity = try show(app, texts)
        let buttons = isStale ? ["Unfollow "] : ["Acknowledge ", "Unfollow "]
        for label in buttons {
          XCTAssertTrue(activity.descendants(matching: .button)
            .matching(NSPredicate(format: "label BEGINSWITH %@", label)).firstMatch.exists, "no \(label)button")
        }
        MonitoringScreens.awaitStableFrame(activity)
        found += try auditSpringboard(activity, name: "\(isStale ? "stale" : "current") \(Self.name(size, appearance))",
                                      contentSize: size)
        NotificationsUI.closeNotificationCenter()
        app.activate()
      }
      // Ended here rather than by the next launch, which would find it running.
      try bring("glance.unfollow", app: app).tap()
      MonitoringUI.expect(app, "glance.follow")
      return found
    }
  }

  /// Audits Springboard and returns every issue `AuditAllowlist.springboardChrome` does not cover. The screenshot is
  /// always kept: the audit does not report text a Live Activity cuts off or hyphenates.
  private func auditSpringboard(_ activity: XCUIElement, name: String,
                                contentSize: LaunchConfiguration.ContentSize) throws -> [String] {
    keepScreenshot(XCUIScreen.main, name: name)
    let frame = activity.frame
    var found: [String] = []
    for types in auditPasses(contentSize) {
      try NotificationsUI.springboard.performAccessibilityAudit(for: types) { issue in
        if let element = issue.element, !frame.contains(element.frame),
           AuditAllowlist.springboardChrome.contains(where: {
             $0.type == issue.auditType
               && $0.identifier == (element.identifier.isEmpty ? element.label : element.identifier)
           }) { return true }
        let element = issue.element.map { "id='\($0.identifier)' label='\($0.label)' frame=\($0.frame)" }
        found.append("\(name) [\(issue.auditType.rawValue)] \(issue.compactDescription): "
                     + "\(issue.detailedDescription) — \(element ?? Self.noElement)")
        return true
      }
      XCTAssertTrue(activity.exists, "\(name): the activity left the screen during the audit")
    }
    return found
  }

  // MARK: App screens

  /// Firing in the typical alerts fixture, with a `host` label.
  private static let firingAlert = "0000000000000001"
  /// Silenced in the typical alerts fixture by its only listed silence.
  private static let silencedAlert = "0000000000000003"

  private static func name(_ size: LaunchConfiguration.ContentSize, _ appearance: XCUIDevice.Appearance) -> String {
    "\(size) \(appearance == .dark ? "dark" : "light")"
  }

  /// Ends the description of an issue the audit gives no element for.
  private static let noElement = "no element"

  /// Runs `body` at both text sizes in light and dark, then fails once with every issue it returned.
  private func inEveryConfiguration(
    _ body: (LaunchConfiguration.ContentSize, XCUIDevice.Appearance) async throws -> [String]) async throws {
    var found: [String] = []
    for size in [LaunchConfiguration.ContentSize.standard, .ax5] {
      for appearance in [XCUIDevice.Appearance.light, .dark] { found += try await body(size, appearance) }
    }
    XCTAssertTrue(found.isEmpty, "\(found.count) audit issue(s):\n" + found.joined(separator: "\n"))
  }

  /// A mock that accepts writes, for `launchPushServer`.
  private func startPushServer() async throws -> MockHarness {
    let harness = try await MockHarness.start(
      self, configuration: .init(controlRoutes: true, pushCapability: true, writes: .available))
    NotificationsScreens.clearPushState(after: self, using: harness)
    return harness
  }

  /// Launches with the mock paired as the push server and writes available.
  private func launchPushServer(_ harness: MockHarness, _ size: LaunchConfiguration.ContentSize,
                                _ appearance: XCUIDevice.Appearance) async throws -> XCUIApplication {
    try await launchLive(harness, size, appearance) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = ["available"]
    }
  }

  /// Launches live in `appearance`, and again if the app still draws the previous one: the device can apply it late.
  private func launchLive(_ harness: MockHarness, _ size: LaunchConfiguration.ContentSize,
                          _ appearance: XCUIDevice.Appearance,
                          configure: (inout LaunchConfiguration) -> Void = { _ in }) async throws -> XCUIApplication {
    useAppearance(appearance)
    for _ in 1...3 {
      let app = try await MonitoringUI.launchLive(harness) { config in
        config.contentSize = size
        configure(&config)
      }
      if WidgetGalleryUI.drawsDark(app) == (appearance == .dark) { return app }
    }
    XCTFail("the app never drew the \(appearance == .dark ? "dark" : "light") appearance")
    return XCUIApplication()
  }

  private func isSilenceFormOpen(_ app: XCUIApplication) -> Bool { app.buttons["glance.silenceForm.cancel"].exists }

  /// The part of the screen no bar covers or fades.
  private func viewport(_ app: XCUIApplication) throws -> CGRect {
    let screen = app.frame
    let covers = try coverage(app)
    let top = covers.topBottom ?? screen.minY
    let bottom = covers.tabBar.map { $0.minY - AuditAllowlist.scrollEdgeBand } ?? screen.maxY - 34
    return CGRect(x: screen.minX, y: top, width: screen.width, height: bottom - top)
  }

  /// What covers the front screen's content, for `AuditAllowlist.ignores`.
  private struct Coverage {
    /// The tab bar, or nil behind the silence form or the Expire sheet.
    var tabBar: CGRect?
    /// Whether screen content (not the tab bar's own labels) lies partly under the tab bar.
    var hasContentUnderTabBar = false
    /// The navigation bar, the "Switched to" banner and everything in them, which stay audited. The shell chrome does
    /// not: content scrolled behind it shows through, and `AccessibilityAuditTests` audits it with nothing behind.
    var topItems: [CGRect] = []
    /// Where the lowest of the navigation bar, the shell chrome and the banner ends.
    var topBottom: CGFloat?
    /// The banner's text, or nil while there is no banner.
    var bannerLabel: String?
  }

  /// The Cancel buttons of the sheets a write control opens.
  private static let sheetCancels = ["glance.silenceForm.cancel", "glance.expire.cancel"]

  /// Reads the coverage from one snapshot, because the banner is gone after a few seconds.
  private func coverage(_ app: XCUIApplication) throws -> Coverage {
    func tree(_ root: any XCUIElementSnapshot) -> [any XCUIElementSnapshot] { [root] + root.children.flatMap(tree) }
    let all = tree(try app.snapshot())
    let isFormOpen = all.contains { Self.sheetCancels.contains($0.identifier) }
    let navigationBar = all.first { bar in
      bar.elementType == .navigationBar
        && (!isFormOpen || tree(bar).contains { Self.sheetCancels.contains($0.identifier) })
    }
    // By its label: over a detail the chrome carries the detail root's identifier.
    let chrome = isFormOpen ? nil
      : all.first { $0.elementType == .button && $0.label.hasPrefix("Active server") }
    let banner = all.first { $0.identifier == Identifiers.switchBanner }

    var coverage = Coverage()
    coverage.bannerLabel = banner?.label
    coverage.topBottom = [navigationBar, chrome, banner].compactMap { $0?.frame.maxY }.max()
    coverage.topItems = [navigationBar, banner].compactMap { $0 }.flatMap(tree).map(\.frame).filter { frame in
      // What the banner lies over is covered, even in the navigation bar.
      banner.map { $0.frame.contains(frame) || !$0.frame.intersects(frame) } ?? true
    }
    if !isFormOpen, let bar = all.first(where: { $0.elementType == .tabBar })?.frame {
      coverage.tabBar = bar
      coverage.hasContentUnderTabBar = all.contains {
        $0.elementType == .staticText && $0.frame.intersects(bar) && !bar.contains($0.frame)
      }
    }
    return coverage
  }

  /// Hides the keyboard, whose own keys would be audited, by dragging the form down into it.
  private func hideKeyboard(_ app: XCUIApplication) {
    let keyboard = app.keyboards.firstMatch
    XCTAssertTrue(keyboard.waitForExistence(timeout: 5), "no keyboard")
    let start = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: 8, dy: keyboard.frame.minY - 80))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 400)))
    XCTAssertTrue(keyboard.waitForNonExistence(timeout: 5), "the keyboard stayed")
  }

  /// Audits the screen until each of `ids` was wholly visible in an audit of every type, scrolling as needed. Fails
  /// when one of them does not exist. `reopen` runs after every clipping check, for a screen whose rows the check can
  /// leave drawn but missing from the element hierarchy.
  private func auditShowing(_ ids: [String], app: XCUIApplication, name: String,
                            contentSize: LaunchConfiguration.ContentSize,
                            reopen: () throws -> Void = {}) throws -> [String] {
    var found: [String] = []
    for types in auditPasses(contentSize) {
      var pending = ids
      while let next = pending.first {
        try bring(next, app: app)
        let area = try viewport(app)
        let shown = pending.filter { id in
          let element = app.element(id)
          return element.exists && area.contains(element.frame)
        }
        // What the edge of the screen cuts off is left to the audit that shows it whole, which each of `ids` gets.
        let cutOff = ids.map { app.element($0) }.filter { $0.exists && !area.contains($0.frame) }.map(\.frame)
        var issues = try auditPass(app, types: types, name: "\(name): \(next)", cutOff: cutOff)
        if types == .textClipped { try reopen() }
        // Text the edge of the scrolling area cuts off can be reported as clipped, without an element. Clipped text
        // is reported wherever it shows, so such an issue counts only when it is still there after small scrolls.
        for distance in [80, -160] as [CGFloat]
        where types == .textClipped && issues.contains(where: { $0.hasSuffix(Self.noElement) }) {
          try bring(next, app: app)
          WidgetGalleryUI.drag(by: distance, in: area, app: app)
          issues = issues.filter { !$0.hasSuffix(Self.noElement) }
            + (try auditPass(app, types: types, name: "\(name): \(next), scrolled by \(distance)"))
          try reopen()
        }
        found += issues
        pending.removeAll { $0 == next || shown.contains($0) }
      }
    }
    return found
  }

  /// Scrolls until `id` is wholly inside the viewport and returns it. Fails when it never is. A lazy list has no element for
  /// a row far off screen, so while there is none this looks further down first, then back up.
  @discardableResult
  private func bring(_ id: String, app: XCUIApplication) throws -> XCUIElement {
    let element = app.element(id)
    let area = try viewport(app)
    for attempt in 1...40 {
      guard element.exists else {
        WidgetGalleryUI.drag(by: area.height * (attempt <= 12 ? 0.9 : -0.9), in: area, app: app)
        continue
      }
      let frame = element.frame
      if area.contains(frame) { return element }
      WidgetGalleryUI.drag(by: frame.midY - area.midY, in: area, app: app)
    }
    XCTFail("\(id) was never wholly on screen: \(element.exists ? "\(element.frame)" : "missing"), area \(area)")
    return element
  }

  /// The audit types to run, as passes over the same screen. The clipping check lays the
  /// screen out again at other text sizes, which can lose the scroll position, so it runs last and on its own. Skipped types as in `AccessibilityAuditTests`.
  private func auditPasses(_ size: LaunchConfiguration.ContentSize,
                           separatingContrast: Bool = false) -> [XCUIAccessibilityAuditType] {
    let rest = XCUIAccessibilityAuditType.all.subtracting([.dynamicType, .textClipped])
    let passes = separatingContrast ? [.contrast, rest.subtracting(.contrast)] : [rest]
    return size == .standard ? passes : passes + [.textClipped]
  }

  /// Audits the current app screen for `types` and returns every issue `AuditAllowlist` does not cover. `onJudged` runs
  /// once, when the audit has judged the screen: at its first issue, before the slow look at each issue's element, or at
  /// its end when it has none. An issue of an element inside one of the `cutOff` frames is left out.
  private func auditPass(_ app: XCUIApplication, types: XCUIAccessibilityAuditType, name: String,
                         covers: Coverage? = nil, cutOff: [CGRect] = [], onJudged: (() -> Void)? = nil) throws -> [String] {
    let covers = try covers ?? coverage(app)
    var judged = false
    var found: [String] = []
    try app.performAccessibilityAudit(for: types) { issue in
      if !judged { judged = true; onJudged?() }
      if AuditAllowlist.ignores(issue, tabBarFrame: covers.tabBar, topBarItemFrames: covers.topItems,
                                topCoverBottom: covers.topBottom,
                                // The clipping check cannot name text it has scrolled away.
                                elementlessUnderTabBar: covers.hasContentUnderTabBar ? .textClipped : [])
      { return true }
      if !cutOff.isEmpty, let frame = issue.element?.frame, cutOff.contains(where: { $0.contains(frame) }) { return true }
      let element = issue.element.map { "id='\($0.identifier)' label='\($0.label)' frame=\($0.frame)" }
      found.append("\(name) [\(issue.auditType.rawValue)] \(issue.compactDescription): "
                   + "\(issue.detailedDescription) — \(element ?? Self.noElement)")
      return true
    }
    if !judged { onJudged?() }
    if !found.isEmpty { keepScreenshot(app, name: name) }
    return found
  }

  private func keepScreenshot(_ source: any XCUIScreenshotProviding, name: String) {
    let shot = XCTAttachment(screenshot: source.screenshot())
    shot.name = "audit-\(name)"
    shot.lifetime = .keepAlways
    add(shot)
  }

  // MARK: Helpers

  private func cell(_ family: String, _ state: String, _ variant: String, app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)[WidgetGalleryUI.cellID(family, state, variant)]
  }

  /// Sets the device appearance; `tearDown` restores the one the test started with.
  private func useAppearance(_ appearance: XCUIDevice.Appearance) {
    if appearanceBefore == nil { appearanceBefore = XCUIDevice.shared.appearance }
    XCUIDevice.shared.appearance = appearance
  }

  /// Audits the current screen and returns every issue `AuditAllowlist` does not cover. The screenshot is kept when
  /// there is one.
  private func audit(_ app: XCUIApplication, name: String, contentSize: LaunchConfiguration.ContentSize,
                     cells: [(id: String, frame: CGRect)], viewport: CGRect) throws -> [String] {
    var types = XCUIAccessibilityAuditType.all.subtracting(.dynamicType)
    if contentSize == .standard { types.subtract(.textClipped) }
    var found: [String] = []
    try app.performAccessibilityAudit(for: types) { issue in
      // The audit reports a text inside a cell without the cell's identifier: name the cell by where the text is.
      let frame = issue.element?.frame
      let cell = frame.flatMap { frame in cells.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } }
      if let cell, !viewport.contains(cell.frame) { return true }
      let identifier = cell?.id ?? issue.element?.identifier
      if AuditAllowlist.entries.contains(where: { $0.type == issue.auditType && $0.identifier == identifier }) { return true }
      let element = issue.element.map { "id='\($0.identifier)' label='\($0.label)' frame=\($0.frame)" }
      found.append("\(name): \(identifier ?? "?") [\(issue.auditType.rawValue)] \(issue.compactDescription): "
                   + "\(issue.detailedDescription) — \(element ?? "no element")")
      return true
    }
    if !found.isEmpty { keepScreenshot(app, name: name) }
    return found
  }
}

extension AuditAllowlist {
  /// Springboard's own elements around a Live Activity, consulted only for an element outside the activity.
  /// `identifier` is the element's identifier or, for an element the system gives none, its exact label.
  static let springboardChrome: [(identifier: String, type: XCUIAccessibilityAuditType, reason: String)] = [
    ("Allow Live Activities from Pulse?", .hitRegion,
     "The question the system adds under an app's first activities. It is text the system draws, not a control; its "
     + "Don't Allow and Allow buttons are separate elements."),
  ]
}
