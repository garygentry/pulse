import XCTest
import PulseKit
import PulseMock

/// The review screenshot set: onboarding, every connection state, Settings and Diagnostics, and each monitoring
/// screen in each of its states (Overview; Alerts Firing, Catalog and Silences; alert detail; Estate Inventory,
/// Coverage and Findings; Timeline; target detail; a chart; Diagnostics with read failures), each case in its own
/// launch. Each screen is attached with a stable name (`<screen>` or `<screen>-<state>`) and kept.
///
/// Runs only in the Screenshots plan (Verify skips this class). `apps/ios/scripts/screenshots` runs it once per
/// device, appearance and text size: the appearance is the simulator's (`simctl ui appearance`), and the text size
/// comes from `PULSE_SCREENSHOT_SIZE` (`default` or `ax5`, passed to the runner as `TEST_RUNNER_PULSE_SCREENSHOT_SIZE`).
/// The landscape tests repeat onboarding, the Overview, Alerts Firing, the Timeline, target detail, the switcher,
/// Settings and a banner state in landscape, named `<screen>-landscape`. Judging truncation in them is a human review.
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

  /// Settings and Diagnostics, in one launch.
  @MainActor
  func testSettingsAndDiagnostics() async throws {
    let harness = try await MockHarness.start(self)
    var config = configuration()
    config.mockServers = [harness.primary.baseURL]
    let app = AppLauncher.launch(config)
    try await expectLive(app)
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")
    capture(app, "settings")

    let row = app.element(Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row")
    row.tap()
    XCTAssertTrue(app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 5), "Diagnostics is not shown")
    capture(app, "diagnostics")
  }

  // MARK: Overview

  @MainActor func testOverviewPopulated() async throws {
    try await shoot("overview-populated") { app, _ in try MonitoringScreens.overview(app) }
  }

  @MainActor func testOverviewEmpty() async throws {
    try await shoot("overview-empty", prepare: { try await $0.select(scenario: "empty", for: .overview) }) { app, _ in
      try MonitoringScreens.overview(app, withData: false)
      // The firing notice sits below the stat cards; at AX5 it starts off screen.
      MonitoringUI.reveal(app, Identifiers.overviewFiringNotCurrent)
    }
  }

  @MainActor func testOverviewAlertsNotCurrent() async throws {
    try await shoot("overview-alerts-not-current", prepare: { harness in
      try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
        var sources = body["sources"] as? [String: Any] ?? [:]
        sources["alerts"] = ["ok": false, "error": "alertmanager timed out",
                             "lastSuccess": "2025-12-31T23:55:00.000Z"] as [String: Any]
        body["sources"] = sources
      }, for: .overview)
    }) { app, _ in
      try MonitoringScreens.overview(app)
      // The firing notice sits below the stat cards; at AX5 it starts off screen.
      MonitoringUI.reveal(app, Identifiers.overviewFiringNotCurrent)
    }
  }

  @MainActor func testOverviewTzFallback() async throws {
    try await shoot("overview-tz-fallback", prepare: { harness in
      try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
        body["estate"] = ["name": "example-estate", "timezone": "Not/AZone", "tzFallback": true]
      }, for: .overview)
    }) { app, _ in
      try MonitoringScreens.overview(app)
      MonitoringUI.expect(app, Identifiers.overviewTzFallback)
    }
  }

  @MainActor func testOverviewStale() async throws {
    try await shoot("overview-stale") { app, harness in
      try MonitoringScreens.overview(app)
      try await harness.primary.apply(.silent)
      _ = MonitoringUI.expectBanner(app, tone: StateText.Tone.warn, timeout: 30)
    }
  }

  // MARK: Alerts

  @MainActor func testAlertsFiringPopulated() async throws {
    try await shoot("alerts-firing-populated") { app, _ in
      try MonitoringScreens.alerts(app, tab: "Firing", list: Identifiers.alertsFiringList)
    }
  }

  @MainActor func testAlertsFiringFilteredEmpty() async throws {
    try await shoot("alerts-firing-filtered-empty") { app, _ in
      try MonitoringScreens.alerts(app, tab: "Firing", list: Identifiers.alertsFiringList)
      // Critical and silenced: no typical alert is both.
      try MonitoringUI.deliver(app, "alerts?tab=firing&sev=critical&state=silenced")
      MonitoringUI.expect(app, Identifiers.alertsFiringFilteredEmpty)
    }
  }

  @MainActor func testAlertsFiringFacetSheet() async throws {
    try await shoot("alerts-firing-facet-sheet") { app, _ in try await MonitoringScreens.facetSheet(app) }
  }

  @MainActor func testAlertsCatalogPopulated() async throws {
    try await shoot("alerts-catalog-populated") { app, _ in
      try MonitoringScreens.alerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    }
  }

  @MainActor func testAlertsCatalogEmpty() async throws {
    try await shoot("alerts-catalog-empty", prepare: { try await $0.select(scenario: "empty", for: .alerts) }) {
      app, _ in
      try MonitoringScreens.alerts(app, tab: "Catalog", list: Identifiers.alertsCatalogEmpty)
    }
  }

  @MainActor func testAlertsSilencesPopulated() async throws {
    try await shoot("alerts-silences-populated") { app, _ in
      try MonitoringScreens.alerts(app, tab: "Silences", list: Identifiers.alertsSilencesList)
    }
  }

  @MainActor func testAlertsSilencesEmpty() async throws {
    try await shoot("alerts-silences-empty", prepare: { try await $0.select(scenario: "empty", for: .alerts) }) {
      app, _ in
      try MonitoringScreens.alerts(app, tab: "Silences", list: Identifiers.alertsSilencesEmpty)
    }
  }

  // MARK: Alert detail

  @MainActor func testAlertDetailActive() async throws {
    try await shoot("alert-detail-active") { app, _ in
      try MonitoringScreens.alertDetail(app, fingerprint: MonitoringScreens.hostDown)
    }
  }

  @MainActor func testAlertDetailNoLongerActive() async throws {
    try await shoot("alert-detail-no-longer-active") { app, _ in
      try MonitoringScreens.alertDetailNoLongerActive(app)
    }
  }

  @MainActor func testAlertDetailRoutingMismatch() async throws {
    try await shoot("alert-detail-routing-mismatch", prepare: { harness in
      try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
        MonitoringUI.editEach(&body, "alerts") { _, alert in
          if alert["fingerprint"] as? String == MonitoringScreens.hostDown { alert["receivers"] = ["pager"] }
        }
      }, for: .alerts)
    }) { app, _ in
      try MonitoringScreens.alertDetail(app, fingerprint: MonitoringScreens.hostDown)
      MonitoringUI.reveal(app, Identifiers.alertDetailRoutingMismatch)
    }
  }

  // MARK: Estate

  @MainActor func testEstateInventoryPopulated() async throws { try await shootEstate("Inventory", .populated) }
  @MainActor func testEstateInventoryEmpty() async throws { try await shootEstate("Inventory", .empty) }
  @MainActor func testEstateInventoryPartUnavailable() async throws {
    try await shootEstate("Inventory", .partUnavailable)
  }
  @MainActor func testEstateCoveragePopulated() async throws { try await shootEstate("Coverage", .populated) }
  @MainActor func testEstateCoverageEmpty() async throws { try await shootEstate("Coverage", .empty) }
  @MainActor func testEstateCoveragePartUnavailable() async throws {
    try await shootEstate("Coverage", .partUnavailable)
  }
  @MainActor func testEstateFindingsPopulated() async throws { try await shootEstate("Findings", .populated) }
  @MainActor func testEstateFindingsEmpty() async throws { try await shootEstate("Findings", .empty) }
  @MainActor func testEstateFindingsPartUnavailable() async throws {
    try await shootEstate("Findings", .partUnavailable)
  }

  // MARK: Timeline

  @MainActor func testTimelineLive() async throws {
    try await shoot("timeline-live") { app, _ in try MonitoringScreens.timeline(app) }
  }

  @MainActor func testTimelinePaused() async throws {
    try await shoot("timeline-paused") { app, _ in try MonitoringScreens.timelinePaused(app) }
  }

  /// A paused window seeded 90 000 s in the past, older than the 24-hour history.
  @MainActor func testTimelineOutOfHistory() async throws {
    try await shoot("timeline-out-of-history", configure: { $0.timelinePausedOffset = 90000 }) { app, _ in
      // No history is read for a window this old, so the screen is reached once the notice shows.
      try MonitoringUI.showTimeline(app, lane: nil)
      MonitoringUI.expect(app, Identifiers.timelineOutOfHistory)
    }
  }

  // MARK: Target detail and charts

  @MainActor func testTargetDetailHost() async throws {
    try await shoot("target-detail-host") { app, _ in
      try MonitoringScreens.target(app, kind: "host", id: MonitoringScreens.host001)
    }
  }

  @MainActor func testTargetDetailService() async throws {
    try await shoot("target-detail-service") { app, _ in
      try MonitoringScreens.target(app, kind: "service", id: MonitoringScreens.web001)
    }
  }

  @MainActor func testTargetDetailNotInEstate() async throws {
    try await shoot("target-detail-not-in-estate") { app, _ in try MonitoringScreens.targetNotInEstate(app) }
  }

  @MainActor func testChartFailure() async throws {
    try await shoot("chart-failure", prepare: {
      try await $0.select(scenario: "error-source-unavailable", for: MonitoringScreens.cpuHistory)
    }) { app, _ in try MonitoringScreens.chartFailure(app) }
  }

  @MainActor func testChartStale() async throws {
    try await shoot("chart-stale", prepare: { harness in
      try await harness.overrideBody(try MonitoringUI.edited(.historyTarget(query: nil)) { $0["stale"] = true },
                                     for: MonitoringScreens.cpuHistory)
    }) { app, _ in
      try MonitoringScreens.target(app, kind: "host", id: MonitoringScreens.host001)
      MonitoringUI.reveal(app, Identifiers.chart(MonitoringScreens.cpuQuery, "stale"))
    }
  }

  // MARK: Diagnostics

  @MainActor func testDiagnosticsReadFailures() async throws {
    try await shoot("diagnostics-read-failures", prepare: {
      try await $0.select(scenario: "error-source-unavailable", for: MonitoringScreens.cpuHistory)
    }) { app, _ in try MonitoringScreens.diagnosticsReadFailures(app) }
  }

  // MARK: Landscape

  @MainActor
  func testOnboardingLandscape() async throws {
    let app = AppLauncher.launch(configuration())
    XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")
    try await rotateToLandscape()
    capture(app, "onboarding-landscape")
  }

  @MainActor func testOverviewLandscape() async throws {
    try await shoot("overview-landscape", landscape: true) { app, _ in try MonitoringScreens.overview(app) }
  }

  @MainActor func testAlertsFiringLandscape() async throws {
    try await shoot("alerts-firing-landscape", landscape: true) { app, _ in
      try MonitoringScreens.alerts(app, tab: "Firing", list: Identifiers.alertsFiringList)
    }
  }

  @MainActor func testTimelineLandscape() async throws {
    try await shoot("timeline-landscape", landscape: true) { app, _ in
      // At AX5 in landscape the toolbar fills the screen, so the first lane is not yet in the lazy stack.
      try MonitoringUI.showTimeline(app, lane: nil)
      MonitoringScreens.settle(app, "the Timeline")
    }
  }

  @MainActor func testTargetDetailLandscape() async throws {
    try await shoot("target-detail-landscape", landscape: true) { app, _ in
      try MonitoringScreens.target(app, kind: "host", id: MonitoringScreens.host001)
    }
  }

  /// The switcher and Settings in landscape, in one launch.
  @MainActor
  func testSwitcherAndSettingsLandscape() async throws {
    let harness = try await MockHarness.start(self)
    var config = configuration()
    config.mockServers = [harness.primary.baseURL]
    let app = AppLauncher.launch(config)
    try await expectLive(app)
    try await rotateToLandscape()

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

  /// The Estate states the set covers.
  enum EstateState: String {
    case populated, empty
    case partUnavailable = "part-unavailable"
  }

  /// Captures Estate `tab` in `state`: the typical estate, a current estate with nothing in it, or coverage and
  /// findings unavailable.
  @MainActor
  private func shootEstate(_ tab: String, _ state: EstateState) async throws {
    try await shoot("estate-\(tab.lowercased())-\(state.rawValue)", prepare: { harness in
      switch state {
      case .populated:
        break
      case .empty:
        try await harness.overrideBody(try MonitoringUI.edited(.estate) { body in
          var model = body["estate"] as? [String: Any] ?? [:]
          for (key, item) in model where item is [Any] { model[key] = [Any]() }
          body["estate"] = model
          body["liveTargets"] = [Any]()
          var coverage = body["coverage"] as? [String: Any] ?? [:]
          var value = coverage["value"] as? [String: Any] ?? [:]
          for (key, item) in value where item is [Any] { value[key] = [Any]() }
          coverage["value"] = value
          body["coverage"] = coverage
          var findings = body["findings"] as? [String: Any] ?? [:]
          var findingsValue = findings["value"] as? [String: Any] ?? [:]
          findingsValue["findings"] = [Any]()
          findings["value"] = findingsValue
          body["findings"] = findings
        }, for: .estate)
      case .partUnavailable:
        try await harness.overrideBody(try MonitoringUI.edited(.estate) { body in
          let unavailable: (String) -> [String: Any] = { message in
            ["availability": ["lastGoodAt": NSNull(), "message": message, "source": "rendered-estate",
                              "state": "unavailable"] as [String: Any],
             "value": NSNull()]
          }
          body["coverage"] = unavailable("Coverage is unavailable.")
          body["findings"] = unavailable("Findings are unavailable.")
        }, for: .estate)
      }
    }) { app, _ in try MonitoringScreens.estate(app, tab: tab) }
  }

  /// Starts a mock (after `prepare` readies its state), launches live at the run's text size (after `configure`),
  /// optionally in landscape, runs `show` and captures `name`.
  @MainActor
  private func shoot(_ name: String, landscape: Bool = false,
                     configure: (inout LaunchConfiguration) -> Void = { _ in },
                     prepare: (MockHarness) async throws -> Void = { _ in },
                     show: (XCUIApplication, MockHarness) async throws -> Void) async throws {
    let harness = try await MockHarness.start(self)
    try await prepare(harness)
    var config = configuration()
    config.mockServers = [harness.primary.baseURL]
    configure(&config)
    let app = AppLauncher.launch(config)
    try await expectLive(app)
    if landscape { try await rotateToLandscape() }
    try await show(app, harness)
    capture(app, name)
  }

  /// Waits for the chrome to name the live state.
  @MainActor
  private func expectLive(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async throws {
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 15), "the chrome is missing", file: file, line: line)
    // A deadline poll on the label: under load a predicate expectation sometimes missed a label that had
    // already turned live.
    let deadline = ContinuousClock.now + .seconds(30)
    while !chrome.label.contains(StateText.live) && ContinuousClock.now < deadline { await Task.yield() }
    XCTAssertTrue(chrome.label.contains(StateText.live),
                  "chrome.server label is '\(chrome.label)', expected to contain '\(StateText.live)'",
                  file: file, line: line)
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
