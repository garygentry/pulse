import XCTest
import PulseKit
import PulseMock

/// The Alerts section against the mock: the three tabs, server order, facet filtering (OR within a facet, AND across
/// facets), filtered-empty, raw unknown severities, no write controls, filters across tabs, pushes and servers,
/// Catalog health, Silences, and stale or unreachable data kept on screen.
final class AlertsUITests: XCTestCase {
  /// Row prefix of the Firing list.
  private static let firingRows = "alerts.firing.row."

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Firing, Catalog and Silences each show their list.
  @MainActor
  func testThreeTabs() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    MonitoringUI.expect(app, Identifiers.alertsFiringRow(0))
    try MonitoringUI.showAlerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    MonitoringUI.expect(app, Identifiers.alertsCatalogRow(0))
    try MonitoringUI.showAlerts(app, tab: "Silences", list: Identifiers.alertsSilencesList)
    MonitoringUI.expect(app, Identifiers.alertsSilencesRow(0))
    try MonitoringUI.showAlerts(app)
    MonitoringUI.expect(app, Identifiers.alertsFiringRow(0))
  }

  /// `empty`: each tab shows its empty state.
  @MainActor
  func testEmpty() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.select(scenario: "empty", for: .alerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    MonitoringUI.expect(app, Identifiers.alertsFiringEmpty)
    try MonitoringUI.showAlerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    MonitoringUI.expect(app, Identifiers.alertsCatalogEmpty)
    try MonitoringUI.showAlerts(app, tab: "Silences", list: Identifiers.alertsSilencesList)
    MonitoringUI.expect(app, Identifiers.alertsSilencesEmpty)
  }

  /// Firing rows keep the fixture's server order; silenced and inhibited rows are present and marked.
  @MainActor
  func testServerOrderWithSilencedAndInhibitedMarked() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    let names = try Self.typicalAlerts().map { $0["name"] as? String ?? "" }
    XCTAssertEqual(names, ["HostDown", "ScrapeTargetUnknown", "ServiceCheckFailing", "HostDiskFilling"])
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, names.count)
    for (index, name) in names.enumerated() {
      let row = MonitoringUI.expect(app, Identifiers.alertsFiringRow(index))
      XCTAssertTrue(row.label.hasPrefix(name), "row \(index) is '\(row.label)', expected \(name)")
    }
    let silenced = app.element(Identifiers.alertsFiringRow(2)).label
    XCTAssertTrue(silenced.lowercased().contains("silenced"), "silenced is not marked: \(silenced)")
    let inhibited = app.element(Identifiers.alertsFiringRow(3)).label
    XCTAssertTrue(inhibited.lowercased().contains("inhibited"), "inhibited is not marked: \(inhibited)")
  }

  /// Two severities OR; adding a state ANDs; the toolbar counts the values; Clear all restores every row.
  @MainActor
  func testFacetOrAnd() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    let alerts = try Self.typicalAlerts()
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, alerts.count)

    // Facet values in first-seen order: severity critical, warning; state firing, silenced, inhibited.
    try Self.openFacets(app)
    try Self.toggle(app, "severity", 0, expecting: "critical")
    try Self.toggle(app, "severity", 1, expecting: "warning")
    try Self.closeFacets(app)
    let orCount = alerts.filter { ["critical", "warning"].contains($0["severity"] as? String) }.count
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, orCount)
    try await Self.expectFilterButton(app, "Filters (2)")

    try Self.openFacets(app)
    try Self.toggle(app, "state", 0, expecting: "firing")
    try Self.closeFacets(app)
    let andCount = alerts.filter {
      ["critical", "warning"].contains($0["severity"] as? String) && $0["state"] as? String == "firing"
    }.count
    XCTAssertEqual(andCount, 2)
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, andCount)
    try await Self.expectFilterButton(app, "Filters (3)")

    try Self.openFacets(app)
    let clearAll = app.buttons[Identifiers.alertsFacetSheetClearAll]
    XCTAssertTrue(clearAll.waitForExistence(timeout: 5), "the sheet has no Clear all")
    clearAll.tap()
    try Self.closeFacets(app)
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, alerts.count)
    try await Self.expectFilterButton(app, "Filters")
  }

  /// Filters that match nothing show the filtered-empty state, whose Clear restores every row.
  @MainActor
  func testFilteredEmptyClears() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    try Self.openFacets(app)
    try Self.toggle(app, "severity", 0, expecting: "critical")
    try Self.toggle(app, "state", 1, expecting: "silenced")
    try Self.closeFacets(app)

    MonitoringUI.expect(app, Identifiers.alertsFiringFilteredEmpty)
    let clear = app.buttons[Identifiers.alertsFiringFilteredEmptyClear]
    XCTAssertTrue(clear.waitForExistence(timeout: 5), "the filtered-empty state has no Clear")
    clear.tap()
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, try Self.typicalAlerts().count)
    XCTAssertFalse(app.element(Identifiers.alertsFiringFilteredEmpty).exists, "the filtered-empty state stayed")
  }

  /// A severity this build does not know is listed under its raw value.
  @MainActor
  func testUnknownSeverityRaw() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { index, alert in if index == 0 { alert["severity"] = "page" } }
    }, for: .alerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    try Self.openFacets(app)
    let values = MonitoringUI.elements(app, prefix: Identifiers.alertsFacetValuePrefix("severity"))
    XCTAssertTrue(values.firstMatch.waitForExistence(timeout: 5), "the sheet lists no severity")
    let labels = values.allElementsBoundByIndex.map(\.label)
    XCTAssertTrue(labels.contains("page"), "the raw severity is not listed: \(labels)")
  }

  /// No acknowledge, silence or expire control on any Alerts tab or on alert detail.
  @MainActor
  func testNoWriteControls() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    Self.expectNoWriteControls(app, on: "Firing")
    try MonitoringUI.showAlerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    Self.expectNoWriteControls(app, on: "Catalog")
    try MonitoringUI.showAlerts(app, tab: "Silences", list: Identifiers.alertsSilencesList)
    Self.expectNoWriteControls(app, on: "Silences")
    // A firing alert and a silenced one: the detail shapes where a write control could appear.
    let fingerprints = try MonitoringUI.typicalAlertFingerprints()
    for fingerprint in [fingerprints[0], fingerprints[2]] {
      try MonitoringUI.openAlertDetail(app, fingerprint: fingerprint)
      MonitoringUI.expect(app, Identifiers.alertDetailName)
      Self.expectNoWriteControls(app, on: "alert detail \(fingerprint)")
      for _ in 0..<3 { app.swipeUp() }
      Self.expectNoWriteControls(app, on: "alert detail \(fingerprint) (scrolled)")
      MonitoringUI.back(app)
    }
  }

  /// Filters survive a tab switch and a push and pop, and reset after a server switch.
  @MainActor
  func testFiltersSurviveTabAndPushResetOnServerSwitch() async throws {
    let harness = try await MockHarness.start(self, count: 2)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    try Self.openFacets(app)
    try Self.toggle(app, "severity", 0, expecting: "critical")
    try Self.closeFacets(app)
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, 1)

    try MonitoringUI.showAlerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    try MonitoringUI.showAlerts(app)
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, 1)
    try await Self.expectFilterButton(app, "Filters (1)")

    app.element(Identifiers.alertsFiringRow(0)).tap()
    MonitoringUI.expect(app, Identifiers.alertDetailRoot)
    MonitoringUI.back(app)
    MonitoringUI.expect(app, Identifiers.alertsFiringList)
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, 1)
    try await Self.expectFilterButton(app, "Filters (1)")

    MonitoringUI.switchServer(app, toPort: harness.mocks[0].baseURL.mockPort)
    let read = try await harness.waitForRequest(.alerts, on: harness.mocks[0], timeout: 15)
    XCTAssertNotNil(read, "the switched-to server's alerts were not read")
    MonitoringUI.expect(app, Identifiers.alertsFiringList, timeout: 15)
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, try Self.typicalAlerts().count, timeout: 15)
    try await Self.expectFilterButton(app, "Filters")
  }

  /// An unhealthy rule reads with the critical status and its error.
  @MainActor
  func testCatalogUnhealthyIsCritical() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "rules") { index, rule in
        if index == 3 {
          rule["health"] = "unhealthy"
          rule["lastError"] = "query timed out after 30s"
        }
      }
    }, for: .alerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)

    let healthy = MonitoringUI.reveal(app, Identifiers.alertsCatalogRow(1))
    XCTAssertFalse(healthy.label.contains("Critical"), "a healthy rule reads critical: \(healthy.label)")
    let unhealthy = MonitoringUI.reveal(app, Identifiers.alertsCatalogRow(3))
    XCTAssertTrue(unhealthy.label.contains("ServiceBackupStale"), "row 3 is '\(unhealthy.label)'")
    // The critical tone's status label (the StatusTables rule-health indirection) and the full error.
    XCTAssertTrue(unhealthy.label.contains("Critical"), "the unhealthy rule is not critical: \(unhealthy.label)")
    XCTAssertTrue(unhealthy.label.contains("query timed out after 30s"), "no error: \(unhealthy.label)")
  }

  /// Silences show their matchers and state.
  @MainActor
  func testSilencesShowMatchersAndState() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app, tab: "Silences", list: Identifiers.alertsSilencesList)

    let first = MonitoringUI.expect(app, Identifiers.alertsSilencesRow(0))
    XCTAssertTrue(first.label.contains("Active"), "silence 0 state: \(first.label)")
    XCTAssertTrue(first.label.contains("alertname=\"ServiceCheckFailing\""), "silence 0 matchers: \(first.label)")
    XCTAssertTrue(first.label.contains("service=\"svc-001\""), "silence 0 matchers: \(first.label)")
    let second = MonitoringUI.expect(app, Identifiers.alertsSilencesRow(1))
    XCTAssertTrue(second.label.contains("Pending"), "silence 1 state: \(second.label)")
    XCTAssertTrue(second.label.contains("host=~"), "silence 1 matchers: \(second.label)")
  }

  /// A silent stream: the chrome turns stale with the age while the rows stay.
  @MainActor
  func testStaleKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    let count = try Self.typicalAlerts().count
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, count)

    try await harness.primary.apply(.silent)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.warn, timeout: 30)
    XCTAssertTrue(banner.label.contains("Last updated"), "the stale banner shows no age: \(banner.label)")
    XCTAssertEqual(MonitoringUI.distinctCount(app, prefix: Self.firingRows), count, "rows were dropped")
  }

  /// An unreachable server: the chrome shows unreachable while the rows stay.
  @MainActor
  func testUnreachableKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    let count = try Self.typicalAlerts().count
    await MonitoringUI.expectCount(app, prefix: Self.firingRows, count)

    try await harness.primary.apply(.unreachable)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.danger, timeout: 45)
    XCTAssertTrue(banner.label.contains(StateText.unreachableTitle), "banner: \(banner.label)")
    XCTAssertEqual(MonitoringUI.distinctCount(app, prefix: Self.firingRows), count, "rows were dropped")
  }

  // MARK: Steps

  @MainActor
  private static func typicalAlerts() throws -> [[String: Any]] {
    try MonitoringUI.fixture(.alerts)["alerts"] as? [[String: Any]] ?? []
  }

  @MainActor
  private static func openFacets(_ app: XCUIApplication, file: StaticString = #filePath,
                                 line: UInt = #line) throws {
    let button = app.buttons[Identifiers.alertsFilters]
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no Filters button", file: file, line: line)
    button.tap()
    XCTAssertTrue(app.buttons[Identifiers.alertsFacetSheetDone].waitForExistence(timeout: 5),
                  "the facet sheet did not open", file: file, line: line)
  }

  @MainActor
  private static func closeFacets(_ app: XCUIApplication, file: StaticString = #filePath,
                                  line: UInt = #line) throws {
    let done = app.buttons[Identifiers.alertsFacetSheetDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the facet sheet has no Done", file: file, line: line)
    done.tap()
    XCTAssertTrue(done.waitForNonExistence(timeout: 5), "the facet sheet did not close", file: file, line: line)
  }

  /// Toggles value `index` of `facet`, checking it is the expected raw value.
  @MainActor
  private static func toggle(_ app: XCUIApplication, _ facet: String, _ index: Int, expecting value: String,
                             file: StaticString = #filePath, line: UInt = #line) throws {
    let row = app.buttons[Identifiers.alertsFacetValue(facet, index)]
    XCTAssertTrue(row.waitForExistence(timeout: 5), "no \(facet) value \(index)", file: file, line: line)
    if !row.isHittable { app.swipeUp() }
    XCTAssertEqual(row.label, value, "\(facet) value \(index)", file: file, line: line)
    let wasSelected = row.isSelected
    row.tap()
    try awaitSelection(row, !wasSelected, file: file, line: line)
  }

  @MainActor
  private static func awaitSelection(_ row: XCUIElement, _ selected: Bool, file: StaticString,
                                     line: UInt) throws {
    let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "selected == %@",
                                                                       NSNumber(value: selected)), object: row)
    XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 5), .completed,
                   "\(row.identifier) selected is not \(selected)", file: file, line: line)
  }

  @MainActor
  private static func expectFilterButton(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath,
                                         line: UInt = #line) async throws {
    let button = app.buttons[Identifiers.alertsFilters]
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no Filters button", file: file, line: line)
    try await expectAttribute(button, NSPredicate(format: "label == %@", title), timeout: 5,
                              description: "be '\(title)'", file: file, line: line)
  }

  /// No button, link, switch or menu item is labelled acknowledge, silence or expire.
  @MainActor
  private static func expectNoWriteControls(_ app: XCUIApplication, on screen: String,
                                            file: StaticString = #filePath, line: UInt = #line) {
    let predicate = NSPredicate(format: "label MATCHES[c] %@", ".*\\b(acknowledge|ack|silence|unsilence|expire)\\b.*")
    for type in [XCUIElement.ElementType.button, .link, .switch, .menuItem] {
      let matches = app.descendants(matching: type).matching(predicate).allElementsBoundByIndex.map(\.label)
      XCTAssertTrue(matches.isEmpty, "\(screen) has write controls: \(matches)", file: file, line: line)
    }
  }
}
