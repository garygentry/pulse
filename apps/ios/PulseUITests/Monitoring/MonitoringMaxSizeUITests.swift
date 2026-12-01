import XCTest
import PulseKit
import PulseMock

/// Every monitoring list and chart at its contract cap: each list scrolls to its end, shows "May be incomplete —
/// showing N" where the server capped it and ends at the fixture's row count; each chart plots its max-size body.
final class MonitoringMaxSizeUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    // Each case scrolls a whole list at its contract cap.
    executionTimeAllowance = 600
  }

  static let host001 = "host:host-001.example.net"

  // MARK: Overview and Alerts

  /// Overview: the firing strip ends at the fixture's alert count with its marker; the grid's host and service
  /// markers read the fixture's counts.
  @MainActor
  func testOverview() async throws {
    let body = try MonitoringUI.fixture(.overview, scenario: "max-size")
    let alerts = (body["alerts"] as? [Any] ?? []).count
    let hosts = body["hosts"] as? [[String: Any]] ?? []
    let services = hosts.reduce(0) { $0 + (($1["services"] as? [Any])?.count ?? 0) }
    let app = try await launch(["max-size": [.overview]])

    try Self.assertListEnd(app, marker: Identifiers.overviewFiringIncomplete, count: alerts,
                           row: Identifiers.overviewFiringRow)
    let hostsMarker = MonitoringUI.scrollToEnd(app, app.element(Identifiers.overviewGridIncompleteHosts),
                                               named: Identifiers.overviewGridIncompleteHosts)
    Self.assertMarker(hostsMarker, count: hosts.count)
    Self.assertMarker(app.element(Identifiers.overviewGridIncompleteServices), count: services)
  }

  /// Alerts Firing ends at the fixture's alert count with its marker.
  @MainActor
  func testFiring() async throws {
    let count = (try MonitoringUI.fixture(.alerts, scenario: "max-size")["alerts"] as? [Any] ?? []).count
    let app = try await launch(["max-size": [.alerts]])
    try MonitoringUI.showAlerts(app)
    try Self.assertListEnd(app, marker: Identifiers.alertsFiringIncomplete, count: count,
                           row: Identifiers.alertsFiringRow)
  }

  /// Alerts Catalog ends at the fixture's rule count with its marker.
  @MainActor
  func testCatalog() async throws {
    let count = (try MonitoringUI.fixture(.alerts, scenario: "max-size")["rules"] as? [Any] ?? []).count
    let app = try await launch(["max-size": [.alerts]])
    try MonitoringUI.showAlerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    try Self.assertListEnd(app, marker: Identifiers.alertsCatalogIncomplete, count: count,
                           row: Identifiers.alertsCatalogRow)
  }

  /// Alerts Silences ends at the fixture's silence count with its marker.
  @MainActor
  func testSilences() async throws {
    let count = (try MonitoringUI.fixture(.alerts, scenario: "max-size")["silences"] as? [Any] ?? []).count
    let app = try await launch(["max-size": [.alerts]])
    try MonitoringUI.showAlerts(app, tab: "Silences", list: Identifiers.alertsSilencesList)
    try Self.assertListEnd(app, marker: Identifiers.alertsSilencesIncomplete, count: count,
                           row: Identifiers.alertsSilencesRow)
  }

  // MARK: Estate

  /// Inventory: the max-size estate declares no hosts (its cap is on live targets, which join onto hosts), so the
  /// tree is the empty state with no host rows and no marker for rows it does not show.
  @MainActor
  func testInventory() async throws {
    let body = try MonitoringUI.fixture(.estate, scenario: "max-size")
    let hosts = ((body["estate"] as? [String: Any])?["hosts"] as? [Any] ?? []).count
    XCTAssertEqual(hosts, 0, "the max-size estate now declares hosts; assert the incomplete marker instead")
    let app = try await launch(["max-size": [.estate]])
    try MonitoringUI.showEstate(app)
    MonitoringUI.expect(app, Identifiers.estateInventoryEmpty, timeout: 15)
    XCTAssertEqual(MonitoringUI.distinctCount(app, prefix: Identifiers.estateHostPrefix), 0)
    XCTAssertFalse(app.element(Identifiers.estateInventoryIncomplete).exists)
  }

  /// Inventory at the 100-host / 300-service cap, over the max-size estate with hosts and services added (see
  /// `MonitoringUI.estateAtHostCap`): the host list ends at host 99 and the live-targets marker reads the fixture's
  /// live-target count.
  @MainActor
  func testInventoryAtHostCap() async throws {
    let liveTargets = (try MonitoringUI.fixture(.estate, scenario: "max-size")["liveTargets"] as? [Any] ?? []).count
    let harness = try await MockHarness.start(self)
    self.harness = harness
    try await harness.overrideBody(try MonitoringUI.estateAtHostCap(), for: .estate)
    let app = try await MonitoringUI.launchLive(harness) { $0.contentSize = .extraSmall }
    try MonitoringUI.showEstate(app)
    MonitoringUI.expect(app, Identifiers.estateHost(0), timeout: 15)

    let marker = MonitoringUI.scrollToEnd(app, app.element(Identifiers.estateInventoryIncomplete),
                                          named: Identifiers.estateInventoryIncomplete)
    Self.assertMarker(marker, count: liveTargets)
    XCTAssertTrue(app.element(Identifiers.estateHost(99)).exists, "host 99 (the last host) is missing")
    XCTAssertFalse(app.element(Identifiers.estateHost(100)).exists, "host 100 exists: more hosts than the body")
  }

  /// Coverage: declared-versus-scraped ends at the fixture's comparison count with its marker.
  @MainActor
  func testCoverage() async throws {
    let body = try MonitoringUI.fixture(.estate, scenario: "max-size")
    let count = ((body["declaredVersusScraped"] as? [String: Any])?["value"] as? [Any] ?? []).count
    let app = try await launch(["max-size": [.estate]])
    try MonitoringUI.showEstate(app, tab: "Coverage")
    MonitoringUI.reveal(app, Identifiers.estateDeclared(0))
    try Self.assertListEnd(app, marker: Identifiers.estateDeclaredIncomplete, count: count,
                           row: Identifiers.estateDeclared)
  }

  /// Findings end at the fixture's finding count with their marker.
  @MainActor
  func testFindings() async throws {
    let body = try MonitoringUI.fixture(.estate, scenario: "max-size")
    let findings = ((body["findings"] as? [String: Any])?["value"] as? [String: Any])?["findings"] as? [Any] ?? []
    let app = try await launch(["max-size": [.estate]])
    try MonitoringUI.showEstate(app, tab: "Findings")
    MonitoringUI.expect(app, Identifiers.estateFindingsRow(0), timeout: 15)
    try Self.assertListEnd(app, marker: Identifiers.estateFindingsIncomplete, count: findings.count,
                           row: Identifiers.estateFindingsRow)
  }

  // MARK: Timeline

  /// Timeline with every host expanded ends at the overview's host count with the lane marker, then the domains
  /// marker; the swimlane draws the max-size lanes, and after a range change the max-size intervals.
  @MainActor
  func testTimeline() async throws {
    let overview = try MonitoringUI.fixture(.overview, scenario: "max-size")
    let hosts = (overview["hosts"] as? [Any] ?? []).count
    let timeline = try MonitoringUI.fixture(.timeline, scenario: "max-size")
    let targets = (timeline["targets"] as? [Any] ?? []).count
    let domains = (timeline["domains"] as? [Any] ?? []).count
    let app = try await launch(["max-size": [.overview, .timeline], "max-size-lanes": [.historyAlerts]])
    try MonitoringUI.showTimeline(app)

    // Expand every host on the way down, in index order: tap each chevron once it is on screen. Querying one
    // identifier at a time keeps each check cheap; a whole-tree chevron query over hundreds of lanes is not.
    let marker = app.element(Identifiers.timelineLanesIncomplete)
    var index = 0
    var swipes = 0
    while index < hosts && swipes < 200 {
      let chevron = app.buttons["\(Identifiers.timelineHostLanePrefix)\(index).disclosure"]
      if chevron.exists && chevron.isHittable {
        chevron.tap()
        index += 1
        continue
      }
      if app.element(Identifiers.timelineHostLane(index)).exists && !chevron.exists {
        index += 1 // a host with no services has no chevron
        continue
      }
      swipes += 1
      if chevron.exists && chevron.frame.midY < app.frame.midY {
        // A swipe carried the chevron past the hittable band (under the pinned toolbar): back up a little, on the
        // label column, which always scrolls.
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.4))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6)))
        continue
      }
      app.swipeUp()
    }
    XCTAssertEqual(index, hosts, "not every host lane could be expanded")
    MonitoringUI.scrollToEnd(app, marker, named: Identifiers.timelineLanesIncomplete)
    Self.assertMarker(marker, count: targets)
    XCTAssertTrue(app.element(Identifiers.timelineHostLane(hosts - 1)).exists, "the last host lane is missing")
    XCTAssertFalse(app.element(Identifiers.timelineHostLane(hosts)).exists, "more host lanes than hosts")
    XCTAssertGreaterThan(MonitoringUI.distinctCount(app, prefix: "timeline.lane.service."), 0,
                         "no service lanes after expanding every host")
    let domainsMarker = MonitoringUI.scrollToEnd(app, app.element(Identifiers.timelineDomainsIncomplete),
                                                 named: Identifiers.timelineDomainsIncomplete)
    Self.assertMarker(domainsMarker, count: domains)
    MonitoringUI.scrollToEnd(app, app.element(Identifiers.timelineSwimlane), named: Identifiers.timelineSwimlane)
    XCTAssertFalse(app.element("timeline.swimlane.failure").exists, "the max-size lanes failed")

    // The interval-heavy alert history, fetched by a range change (the toolbar is pinned, so the picker is shown).
    let harness = try XCTUnwrap(self.harness)
    try await harness.select(scenario: "max-size-intervals", for: .historyAlerts)
    harness.clearRecordedRequests()
    let range = app.segmentedControls[Identifiers.timelineRange]
    XCTAssertTrue(range.waitForExistence(timeout: 5), "no range picker")
    range.buttons.element(boundBy: range.buttons.count - 1).tap()
    let record = try await harness.waitForRequest(.alertHistory, timeout: 10)
    XCTAssertEqual(record?.status, 200, "the max-size intervals were not fetched")
    MonitoringUI.scrollToEnd(app, app.element(Identifiers.timelineSwimlane), named: Identifiers.timelineSwimlane)
    XCTAssertFalse(app.element("timeline.swimlane.failure").exists, "the max-size intervals failed")
  }

  // MARK: Target detail

  /// Target detail with max-size-points history: each chart plots within 2 s of being shown.
  @MainActor
  func testTargetDetail() async throws {
    let app = try await launch(["max-size-points": [.historyTarget(query: nil), .historyEstate(query: nil)],
                                "max-size": [.historyChecks], "max-size-lanes": [.historyAlerts]])
    try assertDetailCharts(app)
  }

  /// Target detail with max-size-series history (1024 series per chart): each chart plots within 2 s.
  @MainActor
  func testTargetDetailSeries() async throws {
    let app = try await launch(["max-size-series": [.historyTarget(query: nil), .historyEstate(query: nil)]])
    try assertDetailCharts(app)
  }

  // MARK: Helpers

  @MainActor private var harness: MockHarness?

  /// Starts a mock with `scenarios` (scenario → operations) selected and launches live at the smallest text size,
  /// so each swipe through a max-size list passes more rows.
  @MainActor
  private func launch(_ scenarios: [String: [MockOperation]]) async throws -> XCUIApplication {
    let harness = try await MockHarness.start(self)
    self.harness = harness
    for (scenario, operations) in scenarios {
      for operation in operations { try await harness.select(scenario: scenario, for: operation) }
    }
    return try await MonitoringUI.launchLive(harness) { $0.contentSize = .extraSmall }
  }

  /// Opens host-001's detail, scrolls to its end, and checks the CPU and memory charts plot within 2 s each.
  @MainActor
  private func assertDetailCharts(_ app: XCUIApplication, file: StaticString = #filePath,
                                  line: UInt = #line) throws {
    try MonitoringUI.deliver(app, "target?kind=host&id=\(Self.host001)", file: file, line: line)
    MonitoringUI.expect(app, Identifiers.targetDetailRoot, file: file, line: line)
    for query in ["host.cpu.utilization", "host.memory.utilization"] {
      MonitoringUI.reveal(app, Identifiers.chart(query), file: file, line: line)
      XCTAssertTrue(app.element(Identifiers.chart(query, "plot")).waitForExistence(timeout: 2),
                    "\(Identifiers.chart(query, "plot")) did not appear within 2 s", file: file, line: line)
      XCTAssertFalse(app.element(Identifiers.chart(query, "failure")).exists, "\(query) failed", file: file, line: line)
    }
    MonitoringUI.scrollToEnd(app, app.element(Identifiers.chart("host.load.1m")), named: "the last host chart",
                             attempts: 10, file: file, line: line)
  }

  /// Scrolls to `marker` (the list's footer), checks it reads `count`, and that the list ends at row `count - 1`.
  @MainActor
  static func assertListEnd(_ app: XCUIApplication, marker: String, count: Int, row: (Int) -> String,
                            file: StaticString = #filePath, line: UInt = #line) throws {
    XCTAssertGreaterThan(count, 0, "the fixture has no rows", file: file, line: line)
    let footer = MonitoringUI.scrollToEnd(app, app.element(marker), named: marker, file: file, line: line)
    assertMarker(footer, count: count, file: file, line: line)
    XCTAssertTrue(app.element(row(count - 1)).exists, "\(row(count - 1)) (the last row) is missing",
                  file: file, line: line)
    XCTAssertFalse(app.element(row(count)).exists, "\(row(count)) exists: more rows than the fixture",
                   file: file, line: line)
  }

  /// Checks an incomplete marker reads "May be incomplete — showing <count>" (counts are grouped, "1,024").
  static func assertMarker(_ marker: XCUIElement, count: Int, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(marker.waitForExistence(timeout: 5), "\(marker) is missing", file: file, line: line)
    let formatted = count.formatted(.number.locale(Locale(identifier: "en_US")))
    XCTAssertTrue(marker.label.contains("May be incomplete — showing \(formatted)"), "marker reads '\(marker.label)'",
                  file: file, line: line)
  }
}
