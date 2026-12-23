import XCTest

/// The glance screenshot states, with `-ax5` appended to a name at that text size:
/// - the Debug widget gallery, one test per family and variant, one image per gallery state, named
///   `gallery-<family>-<state>-<variant>`;
/// - a followed alert's Live Activity, one test per state and place, each in light and dark:
///   `liveactivity-coversheet-<state>-<appearance>` and `liveactivity-island-<compact|expanded>-<state>-<appearance>`.
///
/// The gallery's fixtures are fixed, so two runs show the same data; the Live Activity images also show the clock.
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

  // MARK: Helpers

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
    let suffix = configuration().contentSize == .ax5 ? "-ax5" : ""
    for (appearance, label) in [(XCUIDevice.Appearance.light, "light"), (.dark, "dark")] {
      XCUIDevice.shared.appearance = appearance
      try shoot(app, "\(state.rawValue)-\(label)\(suffix)")
      app.activate()
    }
  }

  @MainActor
  private func apply(_ state: ActivityState, to app: XCUIApplication) throws {
    let fixture = state.fixture
    try LiveActivityUI.apply(event: fixture.event, status: fixture.status, isCurrent: state != .stale, to: app)
  }

  /// Launches at the run's text size and follows a firing alert. The system's own text size is set too, because
  /// Springboard draws the activity. The device's appearance and text size are restored after the test.
  @MainActor
  private func followAlert() async throws -> XCUIApplication {
    executionTimeAllowance = 300
    let appearance = XCUIDevice.shared.appearance
    let textSize = try LiveActivityUI.systemTextSize
    addTeardownBlock { @MainActor in
      XCUIDevice.shared.appearance = appearance
      try LiveActivityUI.setSystemTextSize(textSize)
    }
    let contentSize = configuration().contentSize
    let category: UIContentSizeCategory = contentSize == .ax5 ? .accessibilityExtraExtraExtraLarge : .large
    try LiveActivityUI.setSystemTextSize(category.rawValue)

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

    let suffix = config.contentSize == .ax5 ? "-ax5" : ""
    var captured: [String] = []
    for state in WidgetGalleryUITests.states {
      let id = WidgetGalleryUI.cellID(family, state, variant)
      XCTAssertTrue(try scrollIntoView(state, family, variant, app: app), "\(id) was never wholly on screen")
      captureElement(app.element(id), "gallery-\(family)-\(state)-\(variant)\(suffix)")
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
