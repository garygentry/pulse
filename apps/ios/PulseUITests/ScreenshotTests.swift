import XCTest
import PulseKit
import PulseMock

/// The review screenshot set: onboarding, the live Overview, every connection state, the Alerts section, Settings
/// and Diagnostics. Each screen is attached with a stable name (`<screen>` or `<screen>-<state>`) and kept.
///
/// Runs only in the Screenshots plan (Verify skips this class). `apps/ios/scripts/screenshots` runs it once per
/// device, appearance and text size: the appearance is the simulator's (`simctl ui appearance`), and the text size
/// comes from `PULSE_SCREENSHOT_SIZE` (`default` or `ax5`, passed to the runner as `TEST_RUNNER_PULSE_SCREENSHOT_SIZE`).
/// The landscape tests repeat onboarding, the Overview, the switcher, Settings and a banner state in landscape (the
/// chrome's strip layout), named `<screen>-landscape`. Judging truncation in them is a human review.
/// The tests assert only that each screen was reached; they never compare pixels.
final class ScreenshotTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  override func tearDown() {
    XCUIDevice.shared.orientation = .portrait
  }

  // MARK: Screens

  @MainActor
  func testOnboarding() async throws {
    let app = AppLauncher.launch(configuration())
    XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")
    capture(app, "onboarding")
  }

  /// The live Overview, then the Alerts section, Settings and Diagnostics in the same launch.
  @MainActor
  func testLiveOverviewAndSettings() async throws {
    let harness = try await MockHarness.start(self)
    var config = configuration()
    config.mockServers = [harness.primary.baseURL]
    let app = AppLauncher.launch(config)
    try await expectLive(app)
    XCTAssertTrue(app.element(Identifiers.overviewLastUpdated).waitForExistence(timeout: 10),
                  "the Overview has no data yet")
    capture(app, "overview-live")

    try app.sectionTab("alerts").tap()
    XCTAssertTrue(app.element(Identifiers.alertsRoot).waitForExistence(timeout: 5), "the Alerts section is not shown")
    XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 10), "the Alerts section is loading")
    capture(app, "alerts-live")

    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")
    capture(app, "settings")

    let row = app.element(Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row")
    row.tap()
    XCTAssertTrue(app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 5), "Diagnostics is not shown")
    capture(app, "diagnostics")
  }

  // MARK: Landscape

  @MainActor
  func testOnboardingLandscape() async throws {
    let app = AppLauncher.launch(configuration())
    XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")
    try await rotateToLandscape()
    capture(app, "onboarding-landscape")
  }

  /// The live Overview, the switcher and Settings in landscape, in one launch.
  @MainActor
  func testLiveOverviewAndSettingsLandscape() async throws {
    let harness = try await MockHarness.start(self)
    var config = configuration()
    config.mockServers = [harness.primary.baseURL]
    let app = AppLauncher.launch(config)
    try await expectLive(app)
    try await rotateToLandscape()
    XCTAssertTrue(app.element(Identifiers.overviewLastUpdated).waitForExistence(timeout: 10),
                  "the Overview has no data yet")
    capture(app, "overview-live-landscape")

    // Landscape uses the chrome's strip layout, whose switcher entry is the toolbar's "Servers" button.
    let servers = app.buttons[Identifiers.chromeSwitcherButton]
    XCTAssertTrue(servers.waitForExistence(timeout: 5), "the strip has no Servers button")
    servers.tap()
    let done = app.buttons[Identifiers.switcherDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the switcher did not open")
    capture(app, "switcher-landscape")
    done.tap()
    XCTAssertTrue(done.waitForNonExistence(timeout: 5), "the switcher did not close")

    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")
    capture(app, "settings-landscape")
  }

  /// A state with a connection banner under the strip, in landscape.
  @MainActor
  func testStateStaleLandscape() async throws {
    try await captureState(.stale, landscape: true)
  }

  // MARK: Connection states (debug state override)

  @MainActor func testStateLoading() async throws { try await captureState(.loading) }
  @MainActor func testStateLoadingServerStarting() async throws { try await captureState(.loadingServerStarting) }
  @MainActor func testStateLive() async throws { try await captureState(.live) }
  @MainActor func testStateStale() async throws { try await captureState(.stale) }
  @MainActor func testStateUnreachable() async throws { try await captureState(.unreachable) }
  @MainActor func testStateCertificateNotTrusted() async throws { try await captureState(.certificateNotTrusted) }
  @MainActor func testStateUnhealthyBundle() async throws { try await captureState(.unhealthyBundle) }
  @MainActor func testStateUnhealthyAPI() async throws { try await captureState(.unhealthyAPI) }
  @MainActor func testStateUnhealthyDecoding() async throws { try await captureState(.unhealthyDecoding) }
  @MainActor func testStateUnhealthyNonPulse() async throws { try await captureState(.unhealthyNonPulse) }
  @MainActor func testStateIncompatibleUpdateApp() async throws { try await captureState(.incompatibleUpdateApp) }
  @MainActor func testStateIncompatibleUpdateServer() async throws {
    try await captureState(.incompatibleUpdateServer)
  }

  /// `DebugStateOverride` raw values (DebugSupport), the attachment name, and the state text the chrome shows.
  enum OverrideState: String, CaseIterable {
    case loading = "loading"
    case loadingServerStarting = "loading.serverStarting"
    case live = "live"
    case stale = "stale"
    case unreachable = "unreachable"
    case certificateNotTrusted = "certificateNotTrusted"
    case unhealthyBundle = "serverUnhealthy.bundle"
    case unhealthyAPI = "serverUnhealthy.api"
    case unhealthyDecoding = "serverUnhealthy.decoding"
    case unhealthyNonPulse = "serverUnhealthy.nonPulse"
    case incompatibleUpdateApp = "incompatible.updateApp"
    case incompatibleUpdateServer = "incompatible.updateServer"

    var screenshotName: String {
      switch self {
      case .loading: "state-loading"
      case .loadingServerStarting: "state-loading-server-starting"
      case .live: "state-live"
      case .stale: "state-stale"
      case .unreachable: "state-unreachable"
      case .certificateNotTrusted: "state-certificate-not-trusted"
      case .unhealthyBundle: "state-unhealthy-bundle"
      case .unhealthyAPI: "state-unhealthy-api"
      case .unhealthyDecoding: "state-unhealthy-decoding"
      case .unhealthyNonPulse: "state-unhealthy-non-pulse"
      case .incompatibleUpdateApp: "state-incompatible-update-app"
      case .incompatibleUpdateServer: "state-incompatible-update-server"
      }
    }

    var stateText: String {
      switch self {
      case .loading: StateText.connecting
      case .loadingServerStarting: StateText.serverStarting
      case .live: StateText.live
      case .stale: StateText.stale
      case .unreachable: StateText.unreachable
      case .certificateNotTrusted: StateText.certificate
      case .unhealthyBundle, .unhealthyAPI, .unhealthyDecoding, .unhealthyNonPulse: StateText.unhealthy
      case .incompatibleUpdateApp: StateText.incompatibleUpdateApp
      case .incompatibleUpdateServer: StateText.incompatibleUpdateServer
      }
    }
  }

  // MARK: Steps

  /// Waits for the chrome to name the live state.
  @MainActor
  private func expectLive(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async throws {
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 15), "the chrome is missing", file: file, line: line)
    try await expectAttribute(chrome, NSPredicate(format: "label CONTAINS %@", StateText.live), timeout: 15,
                              description: "contain '\(StateText.live)'", file: file, line: line)
  }

  /// Launches against a mock with `state` forced and captures the Overview section once the chrome names it.
  @MainActor
  private func captureState(_ state: OverrideState, landscape: Bool = false) async throws {
    let harness = try await MockHarness.start(self)
    var config = configuration()
    config.mockServers = [harness.primary.baseURL]
    config.stateOverride = state.rawValue
    let app = AppLauncher.launch(config)
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 15), "the chrome is missing")
    try await expectAttribute(chrome, NSPredicate(format: "label CONTAINS %@", state.stateText), timeout: 15,
                              description: "contain '\(state.stateText)'")
    if landscape {
      try await rotateToLandscape()
      XCTAssertTrue(app.element(Identifiers.chromeBanner).waitForExistence(timeout: 5), "no banner in landscape")
    }
    capture(app, landscape ? "\(state.screenshotName)-landscape" : state.screenshotName)
  }

  /// `image` drawn upright: its orientation flag applied (the attachment's PNG would drop it), then turned a quarter
  /// counter-clockwise if it is still taller than wide (a portrait buffer of a landscape screen).
  private static func upright(_ image: UIImage) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    let size = image.size
    if size.width > size.height {
      return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(at: .zero) }
    }
    return UIGraphicsImageRenderer(size: CGSize(width: size.height, height: size.width), format: format).image {
      context in
      context.cgContext.translateBy(x: 0, y: size.width)
      context.cgContext.rotate(by: -.pi / 2)
      image.draw(at: .zero)
    }
  }

  /// Rotates the simulator to landscape (tear-down returns it to portrait) and returns once the app's layout has
  /// settled: the window is landscape and the frontmost texts stop moving between two polls.
  @MainActor
  private func rotateToLandscape(file: StaticString = #filePath, line: UInt = #line) async throws {
    XCUIDevice.shared.orientation = .landscapeLeft
    let app = XCUIApplication()
    let deadline = ContinuousClock.now + .seconds(10)
    var previous: [CGRect] = []
    while ContinuousClock.now < deadline {
      let window = app.windows.firstMatch.frame
      let frames = [window] + app.staticTexts.allElementsBoundByIndex.prefix(4).map(\.frame)
      if window.width > window.height, frames == previous { return }
      previous = frames
      try await Task.sleep(for: .milliseconds(400))
    }
    XCTFail("the app did not settle in landscape", file: file, line: line)
  }

  /// The launch configuration at the run's text size.
  private func configuration() -> LaunchConfiguration {
    var config = LaunchConfiguration()
    switch ProcessInfo.processInfo.environment["PULSE_SCREENSHOT_SIZE"] {
    case "ax5": config.contentSize = .ax5
    default: config.contentSize = .standard
    }
    return config
  }

  /// Attaches a screenshot of `app` named `name`, kept even when the test passes.
  @MainActor
  private func capture(_ app: XCUIApplication, _ name: String) {
    // In landscape the app's own screenshot comes out sideways and half blank on the simulator, so the screen is
    // captured instead; its buffer is portrait, so it is turned upright.
    let shot = XCUIDevice.shared.orientation.isLandscape
      ? XCTAttachment(image: Self.upright(XCUIScreen.main.screenshot().image))
      : XCTAttachment(screenshot: app.screenshot())
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
