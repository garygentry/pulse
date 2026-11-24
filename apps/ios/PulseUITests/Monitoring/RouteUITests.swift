import XCTest
import PulseKit
import PulseMock

/// `pulse://open/…` routes against the mock: every path opens its destination, back from a detail lands on its
/// section root, list routes apply their tab and filters (also on another server after the switch question), a
/// declined intent is never applied later, and malformed links show the route alert on the Overview root.
final class RouteUITests: XCTestCase {
  /// `typical` HostDown, on `host:host-001.example.net`.
  private static let hostDown = "0000000000000001"
  private static let host = "host:host-001.example.net"
  private static let firingRows = "alerts.firing.row."
  /// The route intent hold (10 s) plus a margin.
  private static let pastHold: TimeInterval = 12

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Each of the five paths opens its destination; an absent fingerprint and an absent target land on their
  /// no-longer-active and not-in-estate states.
  @MainActor
  func testEachRoute() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.open(app, "alert?fp=\(Self.hostDown)")
    MonitoringUI.expect(app, Identifiers.alertDetailRoot)
    let name = MonitoringUI.expect(app, Identifiers.alertDetailName)
    XCTAssertTrue(name.label.contains("HostDown"), "alert route opened '\(name.label)'")

    try MonitoringUI.open(app, "target?kind=host&id=\(Self.host)")
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)
    XCTAssertTrue(MonitoringUI.label(app, containing: "host-001").waitForExistence(timeout: 10),
                  "target route did not open host-001")

    try MonitoringUI.open(app, "alerts")
    MonitoringUI.expect(app, Identifiers.alertsFiringList)
    try MonitoringUI.open(app, "estate")
    MonitoringUI.expect(app, Identifiers.estateRoot)
    try MonitoringUI.open(app, "timeline")
    MonitoringUI.expect(app, Identifiers.timelineRoot)

    try MonitoringUI.open(app, "alert?fp=0123456789abcdef")
    MonitoringUI.expect(app, Identifiers.alertDetailNoLongerActive)
    try MonitoringUI.open(app, "target?kind=host&id=host:absent01")
    MonitoringUI.expect(app, Identifiers.targetDetailNotInEstate)
  }

  /// Back from a routed detail lands straight on the section root, with no list pushed in between.
  @MainActor
  func testBackFromDetail() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.open(app, "alert?fp=\(Self.hostDown)")
    MonitoringUI.expect(app, Identifiers.alertDetailName)
    MonitoringUI.back(app)
    MonitoringUI.expect(app, Identifiers.alertsFiringList)
    XCTAssertTrue(app.element(Identifiers.alertDetailRoot).waitForNonExistence(timeout: 5), "the detail stayed")
    XCTAssertTrue(try app.sectionTab("alerts").isSelected, "back left the Alerts section")

    try MonitoringUI.open(app, "target?kind=host&id=\(Self.host)")
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)
    MonitoringUI.back(app)
    MonitoringUI.expect(app, Identifiers.estateHost(0))
    XCTAssertTrue(app.element(Identifiers.targetDetailRoot).waitForNonExistence(timeout: 5), "the detail stayed")
    XCTAssertTrue(try app.sectionTab("estate").isSelected, "back left the Estate section")
  }

  /// List routes replace the tab and filters; a plain `alerts` link clears them; `target=` is pruned to the value
  /// present (or to the plain id when neither is).
  @MainActor
  func testAlertsFilterRoute() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    let alerts = try MonitoringUI.fixture(.alerts)["alerts"] as? [[String: Any]] ?? []

    try MonitoringUI.open(app, "alerts?sev=critical&tab=firing")
    MonitoringUI.expect(app, Identifiers.alertsFiringList)
    try await MonitoringUI.expectFilterButton(app, "Filters (1)")
    await MonitoringUI.expectCount(app, prefix: Self.firingRows,
                                   alerts.filter { $0["severity"] as? String == "critical" }.count)

    try MonitoringUI.deliver(app, "alerts")
    try await MonitoringUI.expectFilterButton(app, "Filters")
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, alerts.count)

    try MonitoringUI.deliver(app, "alerts?tab=catalog")
    MonitoringUI.expect(app, Identifiers.alertsCatalogList)
    let catalog = app.segmentedControls.firstMatch.buttons["Catalog"]
    XCTAssertTrue(catalog.waitForExistence(timeout: 5) && catalog.isSelected, "the route did not select Catalog")

    try MonitoringUI.deliver(app, "alerts?sev=critical&ack=unacked")
    MonitoringUI.expect(app, Identifiers.alertsFiringList)
    try await MonitoringUI.expectFilterButton(app, "Filters (2)")
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, alerts.filter {
      $0["severity"] as? String == "critical" && ($0["ack"] == nil || $0["ack"] is NSNull)
    }.count)

    // No alert targets host:web01: the alias keeps the one plain value (count 1), which matches nothing.
    try MonitoringUI.deliver(app, "alerts?target=host:web01")
    try await MonitoringUI.expectFilterButton(app, "Filters (1)")
    MonitoringUI.expect(app, Identifiers.alertsFiringFilteredEmpty)

    // A present target: the alias is pruned to that value, so one filter matching its alerts.
    try MonitoringUI.deliver(app, "alerts?target=\(Self.host)")
    try await MonitoringUI.expectFilterButton(app, "Filters (1)")
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, alerts.filter {
      ($0["target"] as? [String: Any])?["id"] as? String == Self.host
    }.count)
  }

  /// An external list link naming the other server asks first; confirmed, its filters apply on that server. A plain
  /// server switch afterwards clears them.
  @MainActor
  func testCrossServerListRoute() async throws {
    let harness = try await MockHarness.start(self, count: 2)
    let app = try await MonitoringUI.launchLive(harness)  // mock 1 active
    let server = try MonitoringUI.serverParam(app, port: harness.mocks[0].baseURL.mockPort)
    try MonitoringUI.showAlerts(app)
    harness.clearRecordedRequests()

    try MonitoringUI.deliver(app, "alerts?sev=critical&\(server)")
    MonitoringUI.answerSwitch(app, "Switch")
    let read = try await harness.waitForRequest(.alerts, on: harness.mocks[0], timeout: 15)
    XCTAssertNotNil(read, "the link's server was not read after the switch")
    MonitoringUI.expect(app, Identifiers.alertsFiringList, timeout: 15)
    try await MonitoringUI.expectFilterButton(app, "Filters (1)")
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, 1, timeout: 15)

    MonitoringUI.switchServer(app, toPort: harness.mocks[1].baseURL.mockPort)
    MonitoringUI.expect(app, Identifiers.alertsFiringList, timeout: 15)
    try await MonitoringUI.expectFilterButton(app, "Filters")
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, try MonitoringUI.typicalAlertFingerprints().count,
                                   timeout: 15)
  }

  /// A list link for the other server, declined: a manual switch there after the hold has expired shows no filter.
  @MainActor
  func testIntentForOtherServerNotApplied() async throws {
    let harness = try await MockHarness.start(self, count: 2)
    let app = try await MonitoringUI.launchLive(harness)  // mock 1 active
    let server = try MonitoringUI.serverParam(app, port: harness.mocks[0].baseURL.mockPort)
    try MonitoringUI.showAlerts(app)
    try await MonitoringUI.expectFilterButton(app, "Filters")

    try MonitoringUI.deliver(app, "alerts?sev=critical&\(server)")
    MonitoringUI.answerSwitch(app, "Cancel")
    // The declined link changes nothing here, through and past the intent hold (an inverted wait).
    let filtered = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", "Filters"),
                                             object: app.buttons[Identifiers.alertsFilters])
    XCTAssertEqual(XCTWaiter().wait(for: [filtered], timeout: Self.pastHold), .timedOut,
                   "the declined link's filter was applied to the current server")

    MonitoringUI.switchServer(app, toPort: harness.mocks[0].baseURL.mockPort)
    let read = try await harness.waitForRequest(.alerts, on: harness.mocks[0], timeout: 15)
    XCTAssertNotNil(read, "the switched-to server's alerts were not read")
    MonitoringUI.expect(app, Identifiers.alertsFiringList, timeout: 15)
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, try MonitoringUI.typicalAlertFingerprints().count,
                                   timeout: 15)
    try await MonitoringUI.expectFilterButton(app, "Filters")
  }

  /// Malformed links show the route alert and land on the Overview root.
  @MainActor
  func testMalformed() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    for link in ["alert?fp=xyz", "alerts?tab=bogus", "target?kind=endpoint&id=x"] {
      try MonitoringUI.showAlerts(app)
      try MonitoringUI.deliver(app, link)
      MonitoringUI.dismissRouteAlert(app, message: "missing information")
      MonitoringUI.expect(app, Identifiers.overviewRoot)
      XCTAssertTrue(try app.sectionTab("overview").isSelected, "\(link) did not land on the Overview")
      XCTAssertFalse(app.element(Identifiers.alertDetailRoot).exists, "\(link) opened alert detail")
      XCTAssertFalse(app.element(Identifiers.targetDetailRoot).exists, "\(link) opened target detail")
    }
  }
}
