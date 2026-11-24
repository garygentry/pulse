import XCTest
import PulseKit
import PulseMock

/// A server switch resets every monitoring section to its root, drops the filters, and shows nothing of the
/// previous server.
final class ServerSwitchUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Mock 0 serves `typical`, mock 1 `empty`. With a filter on Alerts and target detail open on Estate under mock 0,
  /// switching to mock 1 shows each section's root, no filter count and no mock-0 row.
  @MainActor
  func testSwitchResetsRootsAndFilters() async throws {
    let harness = try await MockHarness.start(self, count: 2)
    for operation: MockOperation in [.overview, .alerts, .estate, .timeline] {
      try await harness.select(scenario: "empty", for: operation, on: harness.mocks[1])
    }
    let app = try await MonitoringUI.launchLive(harness)
    MonitoringUI.switchServer(app, toPort: harness.mocks[0].baseURL.mockPort)
    MonitoringUI.expect(app, Identifiers.overviewFiringRow(0), timeout: 15)

    // Mock 0: a filter on Alerts, then a detail pushed on Estate.
    try MonitoringUI.showAlerts(app)
    MonitoringUI.expect(app, Identifiers.alertsFiringRow(3), timeout: 15)
    try MonitoringUI.deliver(app, "alerts?sev=critical")
    try await MonitoringUI.expectFilterButton(app, "Filters (1)")
    MonitoringUI.expect(app, Identifiers.alertsFiringRow(0))
    try MonitoringUI.showEstate(app)
    MonitoringUI.reveal(app, Identifiers.estateHost(0)).tap()
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)

    MonitoringUI.switchServer(app, toPort: harness.mocks[1].baseURL.mockPort)
    let read = try await harness.waitForRequest(.overview, on: harness.mocks[1], timeout: 15)
    XCTAssertNotNil(read, "the switched-to server was not read")

    // Estate: the root, not the previous server's detail, and none of its hosts.
    try MonitoringUI.showEstate(app)
    XCTAssertTrue(app.element(Identifiers.targetDetailRoot).waitForNonExistence(timeout: 10),
                  "the previous server's target detail is still shown")
    XCTAssertFalse(app.element(Identifiers.estateHost(0)).exists, "a mock-0 host row is still shown")

    // Alerts: the root, no filter count, the empty state and no mock-0 row.
    try MonitoringUI.showAlerts(app)
    try await MonitoringUI.expectFilterButton(app, "Filters")
    MonitoringUI.expect(app, Identifiers.alertsFiringEmpty, timeout: 15)
    XCTAssertFalse(app.element(Identifiers.alertsFiringRow(0)).exists, "a mock-0 alert row is still shown")
    XCTAssertFalse(app.element(Identifiers.alertsActiveFilters).exists, "the filter row survived the switch")

    // Timeline and Overview: their roots with none of mock 0's rows.
    try app.sectionTab("timeline").tap()
    MonitoringUI.expect(app, Identifiers.timelineRoot)
    XCTAssertFalse(app.element(Identifiers.timelineHostLane(0)).exists, "a mock-0 lane is still shown")
    try app.sectionTab("overview").tap()
    MonitoringUI.expect(app, Identifiers.overviewRoot)
    MonitoringUI.expect(app, Identifiers.overviewLastUpdated, timeout: 15)
    XCTAssertFalse(app.element(Identifiers.overviewFiringRow(0)).exists, "a mock-0 firing row is still shown")
    XCTAssertFalse(MonitoringUI.elements(app, prefix: Identifiers.overviewHostPrefix).firstMatch.exists,
                   "a mock-0 host cell is still shown")
  }
}
