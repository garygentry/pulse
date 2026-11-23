import XCTest
import PulseKit
import PulseMock

/// The Estate section against the mock: Inventory, Coverage and Findings in their populated, empty and
/// filtered-empty states, unavailable parts that never read as healthy, a live update that keeps the operator's
/// expansion, stale and unreachable data kept on screen, links into target detail and the `estate?tab=` route.
final class EstateUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Each tab populated on `typical`; the `empty` scenario empties Inventory and leaves Coverage and Findings with
  /// their unavailable part markers; a current but empty body shows each tab's empty state. The picker switches tabs.
  @MainActor
  func testInventoryCoverageFindingsStates() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.showEstate(app, tab: "Inventory")
    MonitoringUI.expect(app, Identifiers.estateHost(0))
    MonitoringUI.expect(app, Identifiers.estateFreshness)
    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Coverage")
    MonitoringUI.expect(app, Identifiers.estateCoverageClassTotal(0))
    XCTAssertFalse(app.element(Identifiers.estateHost(0)).exists, "the Coverage tab still shows Inventory rows")
    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Findings")
    MonitoringUI.expect(app, Identifiers.estateFindingsRow(0))
    MonitoringUI.expect(app, Identifiers.estateFindingsRow(1))

    try await harness.select(scenario: "empty", for: .estate)
    MonitoringUI.expect(app, Identifiers.estateFindingsPart)
    XCTAssertFalse(app.element(Identifiers.estateFindingsRow(0)).exists, "the empty estate kept its findings")
    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Coverage")
    MonitoringUI.expect(app, Identifiers.estateCoveragePart)
    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Inventory")
    MonitoringUI.expect(app, Identifiers.estateInventoryEmpty)

    // Current coverage and findings with nothing in them: the tabs' own empty states.
    try await harness.overrideBody(try MonitoringUI.edited(.estate) { body in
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
    _ = try await harness.primary.emitTick(changing: [.estate])
    MonitoringUI.expect(app, Identifiers.estateHost(0))
    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Coverage")
    MonitoringUI.expect(app, Identifiers.estateCoverageEmpty)
    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Findings")
    MonitoringUI.expect(app, Identifiers.estateFindingsEmpty)
  }

  /// A search matching nothing shows the filtered-empty state, and "Clear search" restores the rows; a findings
  /// severity filter matching nothing does the same with "Clear filters".
  @MainActor
  func testSearchFilteredEmpty() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showEstate(app, tab: "Inventory")
    MonitoringUI.expect(app, Identifiers.estateHost(0))

    let search = app.searchFields.firstMatch
    XCTAssertTrue(search.waitForExistence(timeout: 5), "the Inventory has no search field")
    search.tap()
    search.typeText("zzz")
    MonitoringUI.expect(app, Identifiers.estateInventoryFilteredEmpty)
    XCTAssertFalse(app.element(Identifiers.estateHost(0)).exists, "a search matching nothing kept a host row")
    let clear = app.buttons[Identifiers.estateInventoryClearSearch]
    XCTAssertTrue(clear.waitForExistence(timeout: 5), "no Clear search")
    clear.tap()
    MonitoringUI.expect(app, Identifiers.estateHost(0))

    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Findings")
    MonitoringUI.expect(app, Identifiers.estateFindingsRow(0))
    app.buttons[Identifiers.estateFindingsFilter].tap()
    let toggle = app.switches[Identifiers.estateFindingsSeverity("error")]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5), "the filter sheet has no error toggle")
    // The typical estate has warning and info findings only, so an error filter matches nothing.
    (toggle.switches.firstMatch.exists ? toggle.switches.firstMatch : toggle).tap()
    app.buttons["Done"].firstMatch.tap()
    MonitoringUI.expect(app, Identifiers.estateFindingsFilteredEmpty)
    XCTAssertFalse(app.element(Identifiers.estateFindingsRow(0)).exists, "an error filter kept a finding")
    app.buttons[Identifiers.estateFindingsFilteredEmptyClear].tap()
    MonitoringUI.expect(app, Identifiers.estateFindingsRow(0))
  }

  /// Unavailable coverage and findings show their part markers and never "0 gaps" or "No findings"; a host with no
  /// live target reads "Live Unknown"; a channel row shows its credential display text and none of its options.
  @MainActor
  func testPartUnavailableMarkers() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.estate) { body in
      let unavailable: (String) -> [String: Any] = { message in
        ["availability": ["lastGoodAt": NSNull(), "message": message, "source": "rendered-estate",
                          "state": "unavailable"] as [String: Any],
         "value": NSNull()]
      }
      body["coverage"] = unavailable("Coverage is unavailable.")
      body["findings"] = unavailable("Findings are unavailable.")
      let live = body["liveTargets"] as? [[String: Any]] ?? []
      body["liveTargets"] = live.filter {
        ($0["target"] as? [String: Any])?["id"] as? String != "host:host-004.example.net"
      }
    }, for: .estate)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.showEstate(app, tab: "Inventory")
    MonitoringUI.expect(app, Identifiers.estateInventoryCoveragePart)
    // The host row is a container; its link element carries the row's spoken label, which starts with the name.
    let host = app.descendants(matching: .any).matching(NSPredicate(
      format: "label BEGINSWITH %@", "host-004.example.net,")).firstMatch
    MonitoringUI.reveal(app, host, named: "the host-004 row")
    XCTAssertTrue(host.label.contains("Live Unknown"), "a host with no live target reads: \(host.label)")

    let channel = MonitoringUI.reveal(app, Identifiers.estateChannelCredential(0))
    XCTAssertTrue(channel.label.contains("${PULSE_CHAT_WEBHOOK}"), "credential row: \(channel.label)")
    for option in ["room", "retries", "notify"] {
      XCTAssertFalse(MonitoringUI.label(app, containing: option).exists, "a channel option '\(option)' is shown")
    }

    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Coverage")
    MonitoringUI.expect(app, Identifiers.estateCoveragePart)
    XCTAssertFalse(MonitoringUI.label(app, containing: "0 gaps").exists, "unavailable coverage reads '0 gaps'")
    XCTAssertFalse(app.element(Identifiers.estateCoverageEmpty).exists, "unavailable coverage reads as empty")
    MonitoringUI.selectSegment(app, Identifiers.estateTabs, "Findings")
    MonitoringUI.expect(app, Identifiers.estateFindingsPart)
    XCTAssertFalse(MonitoringUI.label(app, containing: "No findings").exists, "unavailable findings read 'No findings'")
    XCTAssertFalse(app.element(Identifiers.estateFindingsEmpty).exists, "unavailable findings read as empty")
  }

  /// A live update that removes one host keeps another host's expansion and the open tab.
  @MainActor
  func testLiveRemovalKeepsExpansion() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showEstate(app, tab: "Inventory")
    app.buttons[Identifiers.estateHostDisclosure(0)].firstMatch.tap()
    MonitoringUI.expect(app, Identifiers.estateService(0, 0))

    try await harness.overrideBody(try MonitoringUI.edited(.estate) { body in
      var estate = body["estate"] as? [String: Any] ?? [:]
      estate["hosts"] = (estate["hosts"] as? [[String: Any]] ?? []).filter {
        $0["name"] as? String != "host-002.example.net"
      }
      estate["services"] = (estate["services"] as? [[String: Any]] ?? []).filter {
        $0["host"] as? String != "host-002.example.net"
      }
      body["estate"] = estate
    }, for: .estate)
    _ = try await harness.primary.emitTick(changing: [.estate])
    MonitoringUI.expectNoLabel(app, containing: "host-002.example.net")
    XCTAssertTrue(app.element(Identifiers.estateHost(0)).staticTexts["host-001.example.net"].exists
                    || MonitoringUI.label(app, containing: "host-001.example.net,").exists,
                  "host-001 is no longer listed")
    MonitoringUI.expect(app, Identifiers.estateService(0, 0))
    MonitoringUI.expect(app, Identifiers.estateService(0, 1))
    XCTAssertTrue(app.segmentedControls[Identifiers.estateTabs].buttons["Inventory"].isSelected,
                  "the live update changed the tab")
  }

  /// A silent stream turns the chrome stale while the Inventory rows stay.
  @MainActor
  func testStaleKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showEstate(app, tab: "Inventory")
    MonitoringUI.expect(app, Identifiers.estateHost(0))

    try await harness.primary.apply(.silent)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.warn, timeout: 30)
    XCTAssertTrue(banner.label.contains(StateText.staleTitle), "banner: \(banner.label)")
    XCTAssertTrue(app.element(Identifiers.estateHost(0)).exists, "stale dropped the Inventory rows")
    XCTAssertTrue(app.element(Identifiers.estateFreshness).exists, "stale dropped the freshness row")
  }

  /// An unreachable server: the chrome says so while the Inventory rows stay.
  @MainActor
  func testUnreachableKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showEstate(app, tab: "Inventory")
    MonitoringUI.expect(app, Identifiers.estateHost(0))

    try await harness.primary.apply(.unreachable)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.danger, timeout: 45)
    XCTAssertTrue(banner.label.contains(StateText.unreachableTitle), "banner: \(banner.label)")
    XCTAssertTrue(app.element(Identifiers.estateHost(0)).exists, "unreachable dropped the Inventory rows")
    XCTAssertTrue(app.element(Identifiers.estateFreshness).exists, "unreachable dropped the freshness row")
  }

  /// A host row opens target detail, and back returns to the Inventory at the same scroll position.
  @MainActor
  func testHostOpensDetailAndBackKeepsScroll() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showEstate(app, tab: "Inventory")
    MonitoringUI.expect(app, Identifiers.estateHost(0))
    app.swipeUp()
    let row = MonitoringUI.reveal(app, Identifiers.estateHost(4))
    let before = row.frame

    row.tap()
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)
    MonitoringUI.back(app)
    let after = MonitoringUI.expect(app, Identifiers.estateHost(4))
    XCTAssertTrue(after.isHittable, "the row is no longer on screen after back")
    XCTAssertEqual(after.frame.minY, before.minY, accuracy: 1, "back changed the scroll position")
  }

  /// Expanding a host shows its services, and collapsing hides them.
  @MainActor
  func testHostExpansionShowsServices() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showEstate(app, tab: "Inventory")
    XCTAssertFalse(app.element(Identifiers.estateService(0, 0)).exists, "hosts start expanded")

    app.buttons[Identifiers.estateHostDisclosure(0)].firstMatch.tap()
    let first = MonitoringUI.expect(app, Identifiers.estateService(0, 0))
    XCTAssertTrue(first.label.contains("svc-001"), "first service: \(first.label)")
    XCTAssertTrue(MonitoringUI.expect(app, Identifiers.estateService(0, 1)).label.contains("svc-002"))
    app.buttons[Identifiers.estateHostDisclosure(0)].firstMatch.tap()
    XCTAssertTrue(app.element(Identifiers.estateService(0, 0)).waitForNonExistence(timeout: 5),
                  "collapsing kept the services")
  }

  /// `pulse://open/estate?tab=findings` lands on the Findings tab.
  @MainActor
  func testFindingsRoute() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.open(app, "estate?tab=findings")
    MonitoringUI.expect(app, Identifiers.estateRoot)
    MonitoringUI.expect(app, Identifiers.estateFindingsRow(0))
    let segment = app.segmentedControls[Identifiers.estateTabs].buttons["Findings"]
    XCTAssertTrue(segment.waitForExistence(timeout: 5) && segment.isSelected, "the route did not select Findings")
  }
}
