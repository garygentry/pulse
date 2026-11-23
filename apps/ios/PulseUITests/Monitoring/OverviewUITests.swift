import XCTest
import PulseKit
import PulseMock

/// The Overview section against the mock: populated and empty content, a not-current or never-succeeded alert
/// source, the time-zone fallback, stale and unreachable data kept on screen, the section switch served from memory,
/// layout and collapse persistence, suppression text, and links into target detail.
final class OverviewUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// `typical`: the header (estate name, time zone, generation time, age) and the five stat cards.
  @MainActor
  func testPopulated() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    let name = MonitoringUI.expect(app, Identifiers.overviewEstateName)
    XCTAssertEqual(name.label, "example-estate")
    XCTAssertTrue(MonitoringUI.expect(app, Identifiers.overviewTimezone).label.contains("UTC"),
                  "the time zone is not shown")
    MonitoringUI.expect(app, Identifiers.overviewGeneratedAt)
    MonitoringUI.expect(app, Identifiers.overviewLastUpdated)
    XCTAssertFalse(app.element(Identifiers.overviewTzFallback).exists, "a valid zone shows the fallback marker")
    for kind in ["hosts", "services", "firing", "coverage", "engine"] {
      MonitoringUI.expect(app, Identifiers.overviewStat(kind))
    }
    MonitoringUI.expect(app, Identifiers.overviewFiringRow(0))
    MonitoringUI.expect(app, Identifiers.overviewFiringRow(1))
    XCTAssertFalse(app.element(Identifiers.overviewFiringNotCurrent).exists, "current alerts read as not current")
  }

  /// `empty`: "No hosts in this estate". The fixture's alert source has never succeeded, so the strip says so and
  /// never reads as all clear; with a current alert source the same empty body reads "No firing alerts".
  @MainActor
  func testEmpty() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.select(scenario: "empty", for: .overview)
    let app = try await MonitoringUI.launchLive(harness)

    let grid = MonitoringUI.reveal(app, Identifiers.overviewGridEmpty)
    XCTAssertTrue(MonitoringUI.label(app, containing: "No hosts in this estate").exists,
                  "the empty grid does not say 'No hosts in this estate': \(grid.debugDescription)")
    app.swipeDown()
    MonitoringUI.expect(app, Identifiers.overviewFiringNotCurrent)
    XCTAssertFalse(app.element(Identifiers.overviewFiringEmpty).exists, "an unobserved source reads as all clear")

    try await harness.overrideBody(try MonitoringUI.edited(.overview, scenario: "empty") { body in
      var sources = body["sources"] as? [String: Any] ?? [:]
      sources["alerts"] = ["ok": true, "error": NSNull(), "lastSuccess": "2026-01-01T00:00:00.000Z"] as [String: Any]
      body["sources"] = sources
    }, for: .overview)
    _ = try await harness.primary.emitTick(changing: [.overview])
    let firing = MonitoringUI.expect(app, Identifiers.overviewFiringEmpty)
    XCTAssertEqual(firing.label, "No firing alerts")
    XCTAssertFalse(app.element(Identifiers.overviewFiringNotCurrent).exists, "a current source reads as not current")
    MonitoringUI.reveal(app, Identifiers.overviewGridEmpty)
  }

  /// A not-current alerts source: the not-current notice, never the all-clear, with the retained rows below it.
  @MainActor
  func testFiringNotCurrent() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try Self.alertsSource(ok: false, lastSuccess: "2025-12-31T23:55:00.000Z",
                                                         alerts: true),
                                   for: .overview)
    let app = try await MonitoringUI.launchLive(harness)

    MonitoringUI.expect(app, Identifiers.overviewFiringNotCurrent)
    XCTAssertFalse(app.element(Identifiers.overviewFiringEmpty).exists, "a not-current source reads as all clear")
    MonitoringUI.expect(app, Identifiers.overviewFiringRow(0))

    // With no rows the all-clear still never shows.
    try await harness.overrideBody(try Self.alertsSource(ok: false, lastSuccess: "2025-12-31T23:55:00.000Z",
                                                         alerts: false),
                                   for: .overview)
    _ = try await harness.primary.emitTick(changing: [.overview])
    XCTAssertTrue(app.element(Identifiers.overviewFiringRow(0)).waitForNonExistence(timeout: 10),
                  "the rows did not update")
    MonitoringUI.expect(app, Identifiers.overviewFiringNotCurrent)
    XCTAssertFalse(app.element(Identifiers.overviewFiringEmpty).exists, "a not-current source reads as all clear")
  }

  /// A source that never succeeded: "No successful observation".
  @MainActor
  func testNeverSucceeded() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try Self.alertsSource(ok: false, lastSuccess: nil, alerts: false), for: .overview)
    let app = try await MonitoringUI.launchLive(harness)

    let notice = MonitoringUI.expect(app, Identifiers.overviewFiringNotCurrent)
    XCTAssertTrue(notice.label.contains("No successful observation"), "notice: \(notice.label)")
    XCTAssertFalse(app.element(Identifiers.overviewFiringEmpty).exists, "a never-succeeded source reads as all clear")
  }

  /// An unparseable estate time zone: the fallback marker, with times in UTC.
  @MainActor
  func testTzFallback() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
      body["estate"] = ["name": "example-estate", "timezone": "Not/AZone", "tzFallback": true]
    }, for: .overview)
    let app = try await MonitoringUI.launchLive(harness)

    MonitoringUI.expect(app, Identifiers.overviewTzFallback)
    XCTAssertTrue(app.element(Identifiers.overviewTimezone).label.contains("UTC"), "the fallback zone is not UTC")
  }

  /// A silent stream: the chrome turns stale with the age while the rows and the last-updated text stay.
  @MainActor
  func testStaleKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    MonitoringUI.expect(app, Identifiers.overviewFiringRow(0))

    try await harness.primary.apply(.silent)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.warn, timeout: 30)
    XCTAssertTrue(banner.label.contains(StateText.staleTitle), "banner: \(banner.label)")
    XCTAssertTrue(banner.label.contains("Last updated"), "the stale banner shows no age: \(banner.label)")
    try Self.expectRetained(app)
  }

  /// An unreachable server: the chrome shows unreachable while the rows and the last-updated text stay.
  @MainActor
  func testUnreachableKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    MonitoringUI.expect(app, Identifiers.overviewFiringRow(0))

    try await harness.primary.apply(.unreachable)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.danger, timeout: 45)
    XCTAssertTrue(banner.label.contains(StateText.unreachableTitle), "banner: \(banner.label)")
    try Self.expectRetained(app)
  }

  /// Returning to a section that already has data shows it at once, from memory, with no new full read.
  @MainActor
  func testSectionSwitchWithData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    try app.sectionTab("overview").tap()
    MonitoringUI.expect(app, Identifiers.overviewRoot)

    harness.clearRecordedRequests()
    try app.sectionTab("alerts").tap()
    XCTAssertTrue(app.element(Identifiers.alertsFiringList).waitForExistence(timeout: 0.3),
                  "the Alerts list was not shown at once")
    // Give a refetch a moment to arrive (a one-second deadline poll), then check none was a full read.
    let deadline = ContinuousClock.now + .seconds(1)
    while ContinuousClock.now < deadline { await Task.yield() }
    let fullReads = try await harness.primary.recordedRequests()
      .filter { $0.method == "GET" && $0.operation == .alerts && $0.status == 200 }
    XCTAssertTrue(fullReads.isEmpty, "the section switch re-read the alerts: \(fullReads.map(\.target))")
  }

  /// A group and sort choice survives a relaunch.
  @MainActor
  func testGroupSortPersistsAcrossRelaunch() async throws {
    let harness = try await MockHarness.start(self)
    var app = try await MonitoringUI.launchLive(harness)
    try Self.choose(app, picker: Identifiers.overviewGroupBy, option: "Status")
    try Self.choose(app, picker: Identifiers.overviewSortBy, option: "Name")
    try await Self.expectPicker(app, Identifiers.overviewGroupBy, shows: "Status")
    try await Self.expectPicker(app, Identifiers.overviewSortBy, shows: "Name")

    app.terminate()
    app = try await MonitoringUI.launchLive(harness) { $0.resetState = false }
    try await Self.expectPicker(app, Identifiers.overviewGroupBy, shows: "Status")
    try await Self.expectPicker(app, Identifiers.overviewSortBy, shows: "Name")
  }

  /// A collapsed group stays collapsed for its server only, across a switch away and back.
  @MainActor
  func testCollapsePersistsPerServer() async throws {
    let harness = try await MockHarness.start(self, count: 2)
    let app = try await MonitoringUI.launchLive(harness)  // the second mock is active
    let firstHost = "\(Identifiers.overviewHostPrefix)0."
    Self.revealGroup(app, 0)
    await MonitoringUI.expectCount(app, prefix: firstHost, 2)

    try Self.toggleGroup(app, 0)
    await MonitoringUI.expectCount(app, prefix: firstHost, 0)

    app.swipeDown()
    MonitoringUI.switchServer(app, toPort: harness.mocks[0].baseURL.mockPort)
    try await MonitoringUI.waitForLive(app)
    Self.revealGroup(app, 0)
    await MonitoringUI.expectCount(app, prefix: firstHost, 2)

    app.swipeDown()
    MonitoringUI.switchServer(app, toPort: harness.mocks[1].baseURL.mockPort)
    try await MonitoringUI.waitForLive(app)
    Self.revealGroup(app, 0)
    await MonitoringUI.expectCount(app, prefix: firstHost, 0)
  }

  /// A suppressed service reads its suppression class and rationale.
  @MainActor
  func testSuppressedRowShowsClassAndRationale() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    let legacy = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND label CONTAINS %@", Identifiers.overviewServicePrefix, "/ legacy")
    ).firstMatch
    MonitoringUI.reveal(app, legacy, named: "the suppressed service")
    XCTAssertTrue(legacy.label.contains("known-expected"), "no suppression class: \(legacy.label)")
    XCTAssertTrue(legacy.label.contains("Scheduled for removal; monitoring is paused."),
                  "no rationale: \(legacy.label)")
  }

  /// A host and a service each open target detail.
  @MainActor
  func testHostAndServiceOpenTargetDetail() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    MonitoringUI.reveal(app, "\(Identifiers.overviewHostPrefix)0.0").tap()
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)
    MonitoringUI.back(app)
    MonitoringUI.expect(app, Identifiers.overviewRoot)

    MonitoringUI.reveal(app, "\(Identifiers.overviewServicePrefix)0.0.0").tap()
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)
  }

  // MARK: Steps

  /// The `typical` overview with its alerts source edited, and its alert rows kept or removed.
  private static func alertsSource(ok: Bool, lastSuccess: String?, alerts: Bool) throws -> Data {
    try MonitoringUI.edited(.overview) { body in
      var sources = body["sources"] as? [String: Any] ?? [:]
      sources["alerts"] = ["ok": ok, "error": "alertmanager timed out",
                           "lastSuccess": lastSuccess.map { $0 as Any } ?? NSNull()] as [String: Any]
      body["sources"] = sources
      if !alerts { body["alerts"] = [] as [Any] }
    }
  }

  /// The firing rows and the last-updated text are still shown.
  @MainActor
  private static func expectRetained(_ app: XCUIApplication, file: StaticString = #filePath,
                                     line: UInt = #line) throws {
    XCTAssertTrue(app.element(Identifiers.overviewFiringRow(0)).exists, "the firing rows were dropped",
                  file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.overviewLastUpdated).exists, "the last-updated text was dropped",
                  file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.overviewGrid).exists, "the grid was dropped", file: file, line: line)
    XCTAssertTrue(app.buttons[Identifiers.overviewGroup(0)].exists, "the grid's groups were dropped",
                  file: file, line: line)
  }

  /// Picks `option` from the menu picker `picker`.
  @MainActor
  private static func choose(_ app: XCUIApplication, picker: String, option: String,
                             file: StaticString = #filePath, line: UInt = #line) throws {
    let control = MonitoringUI.expect(app, picker, file: file, line: line)
    app.scrollTo(control)
    control.tap()
    let item = app.buttons.matching(NSPredicate(format: "label == %@", option))
      .allElementsBoundByIndex.last { $0.isHittable }
    let choice = try XCTUnwrap(item, "the \(picker) menu has no '\(option)'", file: file, line: line)
    choice.tap()
  }

  /// Waits for the menu picker `picker` to show `option`.
  @MainActor
  private static func expectPicker(_ app: XCUIApplication, _ picker: String, shows option: String,
                                   file: StaticString = #filePath, line: UInt = #line) async throws {
    let control = MonitoringUI.expect(app, picker, file: file, line: line)
    try await expectAttribute(control, NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", option, option),
                              timeout: 5, description: "show '\(option)'", file: file, line: line)
  }

  /// Taps the disclosure of group `index`.
  @MainActor
  private static func toggleGroup(_ app: XCUIApplication, _ index: Int, file: StaticString = #filePath,
                                  line: UInt = #line) throws {
    revealGroup(app, index, file: file, line: line).tap()
  }

  /// Scrolls group `index`'s disclosure header (a button) on screen, with room below it for its hosts.
  @MainActor
  @discardableResult
  private static func revealGroup(_ app: XCUIApplication, _ index: Int, file: StaticString = #filePath,
                                  line: UInt = #line) -> XCUIElement {
    let header = app.buttons[Identifiers.overviewGroup(index)]
    MonitoringUI.reveal(app, header, named: Identifiers.overviewGroup(index), file: file, line: line)
    if header.frame.minY > app.windows.firstMatch.frame.midY { app.swipeUp() }
    return header
  }
}
