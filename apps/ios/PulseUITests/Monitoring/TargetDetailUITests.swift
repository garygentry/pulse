import XCTest
import PulseKit
import PulseMock

/// Target detail against the mock: an absent target, a target removed while open, host and service sections and
/// charts, the jumps into Alerts and the owning service, external links, and the chart gap, stale and scrub cases.
final class TargetDetailUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    // Cases scroll a target's full chart stack.
    executionTimeAllowance = 240
  }

  static let host001 = "host:host-001.example.net"
  static let web001 = "svc:host-001.example.net/web"

  /// A target in neither the overview nor the estate: the absent state with "Show Estate".
  @MainActor
  func testAbsentTarget() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.openTarget(app, kind: "host", id: "host:absent01")
    MonitoringUI.expect(app, Identifiers.targetDetailNotInEstate)
    XCTAssertTrue(MonitoringUI.label(app, containing: "Not in the current estate").exists, "no absent title")
    let show = app.buttons[Identifiers.targetDetailShowEstate]
    XCTAssertTrue(show.waitForExistence(timeout: 5), "no Show Estate")
    show.tap()
    MonitoringUI.expect(app, Identifiers.estateRoot)
  }

  /// Removing the open target keeps the detail open under "Not in the current estate" with its last-seen facts.
  @MainActor
  func testRemovedWhileOpen() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)
    MonitoringUI.expect(app, Identifiers.targetDetailStatus)

    try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
      body["hosts"] = (body["hosts"] as? [[String: Any]] ?? []).filter { $0["drilldownId"] as? String != Self.host001 }
    }, for: .overview)
    try await harness.overrideBody(try MonitoringUI.edited(.estate) { body in
      var estate = body["estate"] as? [String: Any] ?? [:]
      estate["hosts"] = (estate["hosts"] as? [[String: Any]] ?? []).filter {
        $0["drilldownId"] as? String != Self.host001
      }
      body["estate"] = estate
    }, for: .estate)
    _ = try await harness.primary.emitTick(changing: [.overview, .estate])

    MonitoringUI.expect(app, Identifiers.targetDetailNotInEstate)
    XCTAssertTrue(MonitoringUI.label(app, containing: "Not in the current estate").exists, "no last-seen banner")
    XCTAssertTrue(app.element(Identifiers.targetDetailRoot).exists, "the detail popped")
    XCTAssertFalse(app.buttons[Identifiers.targetDetailShowEstate].exists, "last-seen facts were dropped")
    MonitoringUI.reveal(app, app.buttons[Identifiers.targetDetailSection("facts")], named: "the facts header")
    XCTAssertTrue(MonitoringUI.label(app, containing: "192.0.2.1").exists, "the last-seen addresses are gone")
  }

  /// A host shows status, signals, alerts, checks, facts and services, and its five host charts.
  @MainActor
  func testHostSectionsAndCharts() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try Self.timelineWithLiveness(), for: .timeline)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)

    MonitoringUI.expect(app, Identifiers.targetDetailStatus)
    for section in ["status", "signals", "alerts", "checks", "facts", "services", "charts"] {
      MonitoringUI.reveal(app, app.buttons[Identifiers.targetDetailSection(section)], named: "the \(section) header")
    }
    XCTAssertFalse(app.buttons[Identifiers.targetDetailSection("hostLink")].exists)
    app.swipeDown()
    MonitoringUI.reveal(app, Identifiers.targetDetailService(0))
    for query in ["host.cpu.utilization", "host.memory.utilization", "host.disk.utilization", "host.load.1m",
                  "estate.liveness"] {
      MonitoringUI.reveal(app, Identifiers.chart(query))
    }
    XCTAssertFalse(app.element(Identifiers.chart("service.deep-health")).exists, "a host shows service charts")
  }

  /// A service shows its host link and its own charts; the host link opens the host.
  @MainActor
  func testServiceHostLinkAndCharts() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "service", id: Self.web001)

    MonitoringUI.reveal(app, Identifiers.chart("service.deep-health"))
    MonitoringUI.reveal(app, Identifiers.chart("endpoint.check.latency"))
    XCTAssertFalse(app.element(Identifiers.chart("host.cpu.utilization")).exists, "a service shows host charts")
    app.swipeDown()
    app.swipeDown()
    let link = MonitoringUI.reveal(app, app.buttons.matching(identifier: Identifiers.targetDetailHostLink).firstMatch,
                                   named: Identifiers.targetDetailHostLink)
    link.tap()
    MonitoringUI.reveal(app, app.buttons[Identifiers.targetDetailSection("services")], named: "the services header")
  }

  /// "Show in Alerts" lands on Firing filtered to the target.
  @MainActor
  func testShowInAlerts() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)

    let button = MonitoringUI.reveal(app, app.buttons[Identifiers.targetDetailShowInAlerts],
                                     named: Identifiers.targetDetailShowInAlerts)
    button.tap()
    MonitoringUI.expect(app, Identifiers.alertsFiringList)
    MonitoringUI.expectMatch(app.buttons[Identifiers.alertsFilters], NSPredicate(format: "label == %@", "Filters (1)"))
    // The typical alerts fixture has two alerts on host-001: HostDown and HostDiskFilling.
    await MonitoringUI.expectCount(app, prefix: "alerts.firing.row.", 2)
    XCTAssertTrue(app.element(Identifiers.alertsFiringRow(0)).label.contains("HostDown"))
    XCTAssertTrue(app.element(Identifiers.alertsFiringRow(1)).label.contains("HostDiskFilling"))
  }

  /// A check row whose endpoint belongs to a service opens that service.
  @MainActor
  func testCheckOpensOwningService() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
      MonitoringUI.editEach(&body, "hosts") { index, host in
        guard host["drilldownId"] as? String == Self.host001 else { return }
        host["checks"] = [["endpoint": "host-001.example.net/web", "lastEvaluatedAt": "2025-12-31T23:59:30.000Z",
                           "responseTimeMs": 42, "success": true] as [String: Any]]
      }
    }, for: .overview)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)

    let check = MonitoringUI.reveal(app, app.buttons.matching(identifier: Identifiers.targetDetailCheck(0)).firstMatch,
                                    named: Identifiers.targetDetailCheck(0))
    check.tap()
    MonitoringUI.reveal(app, Identifiers.chart("service.deep-health"))
  }

  /// An https Grafana link is a link button; a non-http one reads "Link unavailable".
  @MainActor
  func testGrafanaLinkAndUnavailable() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)

    let link = MonitoringUI.reveal(app, app.buttons[Identifiers.targetDetailLink("grafana")], named: "the Grafana link")
    XCTAssertTrue((link.value as? String ?? "").hasPrefix("https://grafana.example.com/"), "link: \(link.debugDescription)")
    XCTAssertFalse(app.element(Identifiers.targetDetailLinkUnavailable).exists)

    try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
      MonitoringUI.editEach(&body, "hosts") { _, host in
        guard host["drilldownId"] as? String == Self.host001 else { return }
        host["grafana"] = ["boardUid": "pulse-host", "url": "ftp://grafana.example.com/d/pulse-host"]
      }
    }, for: .overview)
    _ = try await harness.primary.emitTick(changing: [.overview])
    let unavailable = MonitoringUI.reveal(app, Identifiers.targetDetailLinkUnavailable)
    XCTAssertTrue(unavailable.label.contains("Link unavailable"), "unavailable: \(unavailable.label)")
    XCTAssertFalse(app.buttons[Identifiers.targetDetailLink("grafana")].exists, "a non-http link is a button")
  }

  /// A `null` point splits the plot into two segments (the summary counts one gap); a `stale: true` body shows the
  /// chart's stale marker.
  @MainActor
  func testChartGapAndStale() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.historyTarget(query: nil)) { body in
      var series = body["series"] as? [[String: Any]] ?? []
      var points = series[0]["points"] as? [[Any]] ?? []
      points[10][1] = NSNull()
      series[0]["points"] = points
      body["series"] = series
    }, for: .historyTarget(query: "host.cpu.utilization"))
    try await harness.overrideBody(try MonitoringUI.edited(.historyTarget(query: nil)) { body in
      body["stale"] = true
    }, for: .historyTarget(query: "host.memory.utilization"))
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)

    let plot = MonitoringUI.reveal(app, Identifiers.chart("host.cpu.utilization", "plot"))
    MonitoringUI.expectMatch(plot, NSPredicate(format: "value CONTAINS %@", "gaps"))
    MonitoringUI.reveal(app, Identifiers.chart("host.memory.utilization", "stale"))
    // The memory chart is the unedited body (stale only), so the null point adds exactly one gap to its count.
    let base = MonitoringUI.reveal(app, Identifiers.chart("host.memory.utilization", "plot"))
    MonitoringUI.expectMatch(base, NSPredicate(format: "value CONTAINS %@", "maximum"))
    XCTAssertEqual(Self.gapCount(plot.value as? String ?? ""), Self.gapCount(base.value as? String ?? "") + 1,
                   "gap summaries: \(String(describing: plot.value)) vs \(String(describing: base.value))")
    XCTAssertFalse(app.element(Identifiers.chart("host.cpu.utilization", "stale")).exists, "a fresh chart is stale")
  }

  /// Scrubbing a chart shows a readout ending in the estate time, with the fallback marker when the estate zone fell
  /// back to UTC.
  @MainActor
  func testChartScrubReadout() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)

    var readout = try Self.scrub(app)
    XCTAssertTrue(readout.hasSuffix("UTC"), "readout: \(readout)")
    XCTAssertTrue(readout.range(of: #"^\S+ % at \d{4}-\d{2}-\d{2} \d{2}:\d{2}:\d{2} UTC$"#,
                                options: .regularExpression) != nil, "readout: \(readout)")

    try await harness.overrideBody(try MonitoringUI.edited(.overview) { body in
      body["estate"] = ["name": "example-estate", "timezone": "Not/AZone", "tzFallback": true]
    }, for: .overview)
    _ = try await harness.primary.emitTick(changing: [.overview])
    MonitoringUI.back(app)
    try MonitoringUI.openTarget(app, kind: "host", id: Self.host001)
    readout = try Self.scrub(app)
    XCTAssertTrue(readout.hasSuffix("(TZ not configured — showing UTC)"), "fallback readout: \(readout)")
  }

  // MARK: Helpers

  /// The N of "with N gaps" in a chart summary, 0 when the summary names no gaps.
  static func gapCount(_ summary: String) -> Int {
    guard let range = summary.range(of: #"with (\d+) gaps"#, options: .regularExpression) else { return 0 }
    return Int(summary[range].split(separator: " ")[1]) ?? 0
  }

  /// The typical timeline with `estate.liveness` listed for host-001, so it has all five host charts.
  nonisolated static func timelineWithLiveness() throws -> Data {
    try MonitoringUI.edited(.timeline) { body in
      MonitoringUI.editEach(&body, "targets") { _, target in
        guard (target["target"] as? [String: Any])?["id"] as? String == host001 else { return }
        target["queryIds"] = (target["queryIds"] as? [String] ?? []) + ["estate.liveness"]
      }
    }
  }

  /// Scrubs the CPU chart and returns the plot's spoken value for the selection (the readout's text).
  @MainActor static func scrub(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws -> String {
    let plot = MonitoringUI.reveal(app, Identifiers.chart("host.cpu.utilization", "plot"), file: file, line: line)
    plot.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5))
      .press(forDuration: 0.2, thenDragTo: plot.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
    let readout = app.element(Identifiers.chart("host.cpu.utilization", "readout"))
    XCTAssertTrue(readout.waitForExistence(timeout: 5), "no readout", file: file, line: line)
    return readout.label
  }
}
