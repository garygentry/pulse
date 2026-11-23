import XCTest
import PulseKit
import PulseMock

/// Walks the app through every connection state by driving the in-process mock, one test per mock condition, and
/// back to live. States are read from the chrome's server label and the chrome banner (text and tone, never colour).
/// Recovery uses the operator retry, so no test waits out a reconnect backoff.
final class StateWalkTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  // MARK: Conditions

  /// `.normal`: live, with no banner.
  @MainActor
  func testNormalShowsLive() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await launchLive(harness)
    XCTAssertFalse(element(app, Identifiers.chromeBanner).exists, "a banner is shown while live")
  }

  /// `.notReady`: "Server is starting" in the pending tone, never server unhealthy; recovers on the first tick.
  @MainActor
  func testNotReadyShowsServerStarting() async throws {
    let harness = try await MockHarness.start(self, condition: .notReady)
    let app = AppLauncher.launch(LaunchConfiguration(mockServers: [harness.primary.baseURL]))
    let state = chromeState(app)
    XCTAssertTrue(state.waitForExistence(timeout: 15), "the chrome's server button is missing")
    try await expectState(state, StateText.serverStarting, timeout: 10)
    XCTAssertFalse(element(app, Identifiers.chromeBanner(tone: StateText.Tone.danger)).exists,
                   "a not-ready server is shown as failing")
    XCTAssertFalse(element(app, Identifiers.chromeBanner).exists, "the starting state shows a banner")

    try await harness.primary.apply(.normal)
    _ = try await harness.primary.emitTick(changing: nil)
    try await expectState(state, StateText.live, timeout: 20)
  }

  /// `.silent` after live data: stale (warn) inside the stale window, with the last-updated age; recovers after a
  /// displacement makes the app reconnect.
  @MainActor
  func testSilentStreamGoesStaleThenRecovers() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await launchLive(harness)
    let state = chromeState(app)

    let silentAt = ContinuousClock.now
    try await harness.primary.apply(.silent)
    try await expectState(state, StateText.stale, timeout: 25)
    let elapsed = silentAt.duration(to: .now)
    XCTAssertGreaterThanOrEqual(elapsed, .seconds(9), "stale too early: \(elapsed)")
    XCTAssertLessThanOrEqual(elapsed, .seconds(20), "stale too late: \(elapsed)")
    let banner = try await expectBanner(app, tone: StateText.Tone.warn, containing: [StateText.staleTitle])
    XCTAssertTrue(banner.label.contains("Last updated"), "the stale banner shows no age: \(banner.label)")

    try await harness.primary.apply(.displaceStream)  // ends the silent stream
    try await expectState(state, StateText.live, timeout: 30)
    XCTAssertTrue(element(app, Identifiers.chromeBanner).waitForNonExistence(timeout: 5), "the banner stayed")
  }

  /// `.unreachable`: unreachable (danger) with both causes named; recovers through the banner's Retry.
  @MainActor
  func testUnreachableThenRecovers() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await launchLive(harness)
    let state = chromeState(app)

    try await harness.primary.apply(.unreachable)
    try await expectState(state, StateText.unreachable, timeout: 40)
    _ = try await expectBanner(app, tone: StateText.Tone.danger,
                               containing: [StateText.unreachableTitle, StateText.unreachableNetworkCause,
                                            StateText.unreachableDownCause])

    XCTAssertTrue(element(app, Identifiers.chromeRetry).waitForExistence(timeout: 5), "the banner offers no Retry")
    try await harness.primary.apply(.normal)
    try await recoverWithBannerRetry(app, harness: harness)
  }

  /// `.unhealthy`: the next read fails with the bundle error; server unhealthy (danger) shows the server's reason.
  @MainActor
  func testUnhealthyShowsReason() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await launchLive(harness)
    let state = chromeState(app)

    try await harness.primary.apply(.unhealthy)
    _ = try await harness.primary.emitTick(changing: [.overview])
    try await expectState(state, StateText.unhealthy, timeout: 10)
    let banner = try await expectBanner(app, tone: StateText.Tone.danger,
                                        containing: [StateText.unhealthyTitle, StateText.unhealthyBundlePrefix])
    // The mock's bundle-error fixture message.
    XCTAssertTrue(banner.label.contains("Required estate model is missing"), "no server reason: \(banner.label)")

    XCTAssertTrue(element(app, Identifiers.chromeRetry).waitForExistence(timeout: 5), "the banner offers no Retry")
    try await harness.primary.apply(.normal)
    try await recoverWithBannerRetry(app, harness: harness)
  }

  /// `.nonPulse`: an HTML answer is server unhealthy (danger) with the authentication or non-Pulse page reason.
  @MainActor
  func testNonPulseShowsAuthenticationReason() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await launchLive(harness)

    try await harness.primary.apply(.nonPulse)
    try retryFromDiagnostics(app)
    try await expectChromeState(app, StateText.unhealthy, timeout: 10)
    _ = try await expectBanner(app, tone: StateText.Tone.danger,
                               containing: [StateText.unhealthyTitle, StateText.unhealthyNonPulse])

    XCTAssertTrue(element(app, Identifiers.chromeRetry).waitForExistence(timeout: 5), "the banner offers no Retry")
    try await harness.primary.apply(.normal)
    try await recoverWithBannerRetry(app, harness: harness)
  }

  /// `.incompatible(.serverTooOld)`: incompatible (neutral), "update the server"; every monitoring section is gated,
  /// Settings and Diagnostics stay usable, and neither the stream nor the overview is read after the handshake.
  @MainActor
  func testIncompatibleServerTooOld() async throws {
    try await walkIncompatible(.serverTooOld, label: StateText.incompatibleUpdateServer,
                               message: StateText.incompatibleUpdateServerMessage)
  }

  /// `.incompatible(.clientTooOld)`: incompatible (neutral), "update the app"; gated as above.
  @MainActor
  func testIncompatibleClientTooOld() async throws {
    try await walkIncompatible(.clientTooOld, label: StateText.incompatibleUpdateApp,
                               message: StateText.incompatibleUpdateAppMessage)
  }

  /// `.displaceStream`: the stream ends cleanly; the app stays live and reconnects no sooner than the floor.
  @MainActor
  func testDisplacedStreamStaysLiveAndReconnectsAtFloor() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await launchLive(harness)
    let state = chromeState(app)

    harness.clearRecordedRequests()
    let displacedAt = ContinuousClock.now
    try await harness.primary.apply(.displaceStream)
    let reconnect = try await harness.waitForRequest(.events, timeout: 30)
    let record = try XCTUnwrap(reconnect, "the app did not reconnect after displacement")
    let gap = displacedAt.duration(to: record.receivedAt)
    XCTAssertGreaterThanOrEqual(gap, .seconds(9), "reconnected before the displacement floor: \(gap)")
    XCTAssertTrue(state.label.contains(StateText.live), "displacement left live: \(state.label)")
    XCTAssertFalse(element(app, Identifiers.chromeBanner).exists, "displacement shows a banner")
  }

  /// Not producible by the mock (no TLS): the debug state override shows certificate not trusted (danger) with its
  /// remedy, and the banner offers no way to bypass the certificate.
  @MainActor
  func testCertificateNotTrustedFromStateOverride() async throws {
    let harness = try await MockHarness.start(self)
    var configuration = LaunchConfiguration(mockServers: [harness.primary.baseURL])
    configuration.stateOverride = "certificateNotTrusted"
    let app = AppLauncher.launch(configuration)
    let state = chromeState(app)
    XCTAssertTrue(state.waitForExistence(timeout: 15), "the chrome's server button is missing")
    try await expectState(state, StateText.certificate, timeout: 10)
    let banner = try await expectBanner(app, tone: StateText.Tone.danger,
                                        containing: [StateText.certificateTitle, "Certificate Trust Settings"])
    let controls = element(app, Identifiers.chromeBanner).buttons.allElementsBoundByIndex.map(\.identifier)
    XCTAssertEqual(controls, [Identifiers.chromeRetry], "the certificate banner offers \(controls)")
  }

  // MARK: Steps

  /// Launches the app against `harness.primary` and waits for live.
  @MainActor
  private func launchLive(_ harness: MockHarness, file: StaticString = #filePath,
                          line: UInt = #line) async throws -> XCUIApplication {
    let app = AppLauncher.launch(LaunchConfiguration(mockServers: [harness.primary.baseURL]))
    let state = chromeState(app)
    XCTAssertTrue(state.waitForExistence(timeout: 15), "the chrome's server button is missing",
                  file: file, line: line)
    try await expectState(state, StateText.live, timeout: 15, file: file, line: line)
    return app
  }

  @MainActor
  private func walkIncompatible(_ side: Compatibility, label: String, message: String) async throws {
    let harness = try await MockHarness.start(self)
    let app = try await launchLive(harness)

    try await harness.primary.apply(.incompatible(side))
    harness.clearRecordedRequests()
    try retryFromDiagnostics(app)
    let handshake = try await harness.waitForRequest(.session, timeout: 10)
    let sessionAt = try XCTUnwrap(handshake, "the retry sent no handshake").receivedAt
    try await expectChromeState(app, label, timeout: 10)
    _ = try await expectBanner(app, tone: StateText.Tone.neutral, containing: [StateText.incompatibleTitle, message])

    // Every monitoring section shows the incompatible state instead of its content.
    for section in ["alerts", "estate", "timeline", "overview"] {
      try tab(app, section).tap()
      let gate = element(app, Identifiers.stateView(tone: StateText.Tone.neutral))
      XCTAssertTrue(gate.waitForExistence(timeout: 5), "the \(section) section is not gated")
      XCTAssertTrue(gate.staticTexts.allElementsBoundByIndex.contains { $0.label.contains(message) },
                    "the \(section) gate does not say '\(message)'")
    }
    for root in [Identifiers.overviewRoot, Identifiers.alertsRoot, Identifiers.estateRoot, Identifiers.timelineRoot] {
      XCTAssertFalse(element(app, root).exists, "\(root) is built for an incompatible server")
    }

    // Settings and Diagnostics stay usable. The Settings tab still shows the Diagnostics screen the retry used.
    try tab(app, "settings").tap()
    if !element(app, Identifiers.diagnosticsRoot).waitForExistence(timeout: 2) {
      element(app, Identifiers.settingsDiagnosticsRow).tap()
    }
    let diagnosticsState = element(app, Identifiers.diagnosticsState)
    XCTAssertTrue(diagnosticsState.waitForExistence(timeout: 5), "Diagnostics is not usable while incompatible")
    XCTAssertTrue(diagnosticsState.label.contains(label), "Diagnostics state: \(diagnosticsState.label)")
    app.navigationBars.buttons.element(boundBy: 0).tap()
    XCTAssertTrue(element(app, Identifiers.settingsDiagnosticsRow).waitForExistence(timeout: 5),
                  "Settings is not usable while incompatible")
    XCTAssertTrue(app.allServerRows.firstMatch.exists, "Settings lists no server while incompatible")
    try tab(app, "overview").tap()

    // Nothing but the handshake reached the server: no stream, no overview read.
    let reads = try await harness.primary.recordedRequests()
      .filter { ($0.operation == .events || $0.operation == .overview) && $0.receivedAt > sessionAt }
    XCTAssertTrue(reads.isEmpty, "the app read from an incompatible server: \(reads.map(\.target))")

    XCTAssertTrue(element(app, Identifiers.chromeRetry).waitForExistence(timeout: 5), "the banner offers no Retry")
    try await harness.primary.apply(.normal)
    try await recoverWithBannerRetry(app, harness: harness)
  }

  /// Taps the banner's Retry and waits for live in the chrome with the Overview back.
  ///
  /// The app may reconnect on its own once the mock is healthy again (a network path change brings the retry
  /// forward), and then the banner and its Retry are already gone. That still is recovery to live, so the tap is
  /// skipped in that case. Callers that must prove the banner offers Retry check it before restoring the mock.
  @MainActor
  private func recoverWithBannerRetry(_ app: XCUIApplication, harness: MockHarness,
                                      file: StaticString = #filePath, line: UInt = #line) async throws {
    let retry = element(app, Identifiers.chromeRetry)
    let chrome = element(app, Identifiers.chromeServer)
    let offered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      retry.exists || chrome.label.hasSuffix(". \(StateText.live).")
    }, object: nil)
    let found = await XCTWaiter().fulfillment(of: [offered], timeout: 5)
    XCTAssertEqual(found, .completed, "the banner offers no Retry", file: file, line: line)
    if retry.exists {
      // Retry can still vanish between the check and the tap when the app reconnects on its own; the live checks
      // below prove recovery either way, so a missed tap is not a failure.
      let options = XCTExpectedFailure.Options()
      options.isStrict = false
      XCTExpectFailure("Retry vanished before the tap: the app reconnected on its own", options: options) {
        retry.tap()
      }
    }
    let state = chromeState(app)
    XCTAssertTrue(state.waitForExistence(timeout: 20), "the chrome did not come back", file: file, line: line)
    try await expectState(state, StateText.live, timeout: 20, file: file, line: line)
    XCTAssertTrue(element(app, Identifiers.overviewRoot).waitForExistence(timeout: 20),
                  "the Overview did not come back", file: file, line: line)
    XCTAssertTrue(element(app, Identifiers.chromeBanner).waitForNonExistence(timeout: 5), "the banner stayed",
                  file: file, line: line)
  }

  /// The operator retry from a state without a banner: Settings → Diagnostics → Retry, then back to Overview.
  @MainActor
  private func retryFromDiagnostics(_ app: XCUIApplication) throws {
    try tab(app, "settings").tap()
    let row = element(app, Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(row.waitForExistence(timeout: 5), "Settings has no Diagnostics row")
    row.tap()
    let retry = app.buttons[Identifiers.diagnosticsRetry]
    XCTAssertTrue(retry.waitForExistence(timeout: 5), "Diagnostics has no Retry")
    retry.tap()
    try tab(app, "overview").tap()
  }

  /// Waits for the chrome's server button to name `state` (readable on every section, gated or not).
  @MainActor
  private func expectChromeState(_ app: XCUIApplication, _ state: String, timeout: TimeInterval,
                                 file: StaticString = #filePath, line: UInt = #line) async throws {
    let chrome = element(app, Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 5), "the chrome is missing", file: file, line: line)
    try await expectAttribute(chrome, NSPredicate(format: "label CONTAINS %@", state), timeout: timeout,
                              description: "contain '\(state)'", file: file, line: line)
  }

  /// Waits for the banner in `tone` and checks that its text contains every string in `texts`.
  @MainActor
  private func expectBanner(_ app: XCUIApplication, tone: String, containing texts: [String],
                            file: StaticString = #filePath, line: UInt = #line) async throws -> XCUIElement {
    let banner = element(app, Identifiers.chromeBanner(tone: tone))
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner in the \(tone) tone", file: file, line: line)
    for text in texts {
      XCTAssertTrue(banner.label.contains(text), "banner '\(banner.label)' lacks '\(text)'", file: file, line: line)
    }
    return banner
  }

  // MARK: Queries

  private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any)[identifier]
  }

  /// The chrome's server button, whose label contains the connection-state text.
  private func chromeState(_ app: XCUIApplication) -> XCUIElement {
    element(app, Identifiers.chromeServer)
  }

  /// Waits for `element`'s label to contain `state` (the chrome's label also names the server).
  @MainActor
  private func expectState(_ element: XCUIElement, _ state: String, timeout: TimeInterval,
                           file: StaticString = #filePath, line: UInt = #line) async throws {
    try await expectAttribute(element, NSPredicate(format: "label CONTAINS %@", state), timeout: timeout,
                              description: "contain '\(state)'", file: file, line: line)
  }

  /// A section's tab-bar button. SwiftUI does not always carry a `Tab`'s identifier onto the tab-bar button, so the
  /// section's tab title (AppShell `section.*`, unique in the tab bar) also matches.
  private func tab(_ app: XCUIApplication, _ section: String) throws -> XCUIElement {
    let titles = ["overview": "Overview", "alerts": "Alerts", "estate": "Estate", "timeline": "Timeline",
                  "settings": "Settings"]
    let title = try XCTUnwrap(titles[section], "unknown section \(section)")
    let button = app.tabBars.buttons
      .matching(NSPredicate(format: "identifier == %@ OR label == %@", Identifiers.tab(section), title)).firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no tab for \(section)")
    return button
  }
}

/// Waits until `element` satisfies `predicate`.
@MainActor
func expectAttribute(_ element: XCUIElement, _ predicate: NSPredicate, timeout: TimeInterval, description: String,
                     file: StaticString = #filePath, line: UInt = #line) async throws {
  let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
  let result = await XCTWaiter().fulfillment(of: [expectation], timeout: timeout)
  XCTAssertEqual(result, .completed, "\(element.identifier) label is '\(element.label)', expected to \(description)",
                 file: file, line: line)
}
