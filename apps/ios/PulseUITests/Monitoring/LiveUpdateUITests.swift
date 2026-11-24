import XCTest
import PulseKit
import PulseMock

/// Live updates in place: a new firing row appears within the live budget without moving the rows already on
/// screen, and an open sheet or detail stays presented across the update.
final class LiveUpdateUITests: XCTestCase {
  /// The live budget (1 s) plus the UI tolerance (0.5 s).
  private static let liveBudget: TimeInterval = 1.5

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// A tick adding an alert: the new row appears within 1.5 s and the first visible row's frame does not move.
  @MainActor
  func testFiringRowAppearsInPlace() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    let count = try MonitoringUI.typicalAlertFingerprints().count
    await MonitoringUI.expectCount(app, prefix: "alerts.firing.row.", count)

    // Scroll the list, then note the first visible row.
    app.element(Identifiers.alertsFiringList).swipeUp(velocity: .slow)
    let first = try XCTUnwrap(Self.firstVisibleRow(app, count: count), "no Firing row is visible")
    let frame = first.frame

    let body = try Self.withAddedAlert()
    try await harness.overrideBody(body, for: .alerts)
    _ = try await harness.primary.emitTick(changing: [.alerts])
    let added = app.element(Identifiers.alertsFiringRow(count))
    let start = ContinuousClock.now
    XCTAssertTrue(added.waitForExistence(timeout: Self.liveBudget),
                  "\(Identifiers.alertsFiringRow(count)) did not appear within \(Self.liveBudget) s")
    let elapsed = ContinuousClock.now - start
    XCTAssertLessThanOrEqual(elapsed, .milliseconds(Int(Self.liveBudget * 1000)), "the row took \(elapsed)")
    XCTAssertEqual(first.frame, frame, "the first visible row moved when the new row arrived")
  }

  /// An open facet sheet and an open alert detail stay presented across a live tick.
  @MainActor
  func testOpenDetailRetained() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    let count = try MonitoringUI.typicalAlertFingerprints().count

    // The facet sheet.
    app.buttons[Identifiers.alertsFilters].tap()
    let done = app.buttons[Identifiers.alertsFacetSheetDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the facet sheet did not open")
    harness.clearRecordedRequests()
    try await harness.overrideBody(try Self.withAddedAlert(), for: .alerts)
    _ = try await harness.primary.emitTick(changing: [.alerts])
    try await Self.expectAlertsRead(harness)
    // The new alert's values reach the open sheet, which stays up.
    MonitoringUI.expect(app, Identifiers.alertsFacetValue("severity", 2), timeout: 10)
    XCTAssertTrue(done.exists, "the facet sheet closed on the live update")
    done.tap()
    XCTAssertTrue(done.waitForNonExistence(timeout: 5), "the facet sheet did not close")
    await MonitoringUI.expectCount(app, prefix: "alerts.firing.row.", count + 1)

    // Alert detail.
    app.element(Identifiers.alertsFiringRow(0)).tap()
    let name = MonitoringUI.expect(app, Identifiers.alertDetailName)
    XCTAssertTrue(name.label.contains("HostDown"), "detail name: \(name.label)")
    harness.clearRecordedRequests()
    try await harness.overrideBody(nil, for: .alerts)
    _ = try await harness.primary.emitTick(changing: [.alerts])
    try await Self.expectAlertsRead(harness)
    XCTAssertTrue(app.element(Identifiers.alertDetailRoot).exists, "the detail closed on the live update")
    XCTAssertTrue(app.element(Identifiers.alertDetailName).label.contains("HostDown"), "the detail lost its alert")
    XCTAssertFalse(app.element(Identifiers.alertDetailNoLongerActive).exists, "a still-firing alert reads inactive")
  }

  // MARK: Steps

  /// The typical alerts body with a fifth, info-severity alert appended (server order puts it last).
  nonisolated private static func withAddedAlert() throws -> Data {
    try MonitoringUI.edited(.alerts) { body in
      var alerts = body["alerts"] as? [[String: Any]] ?? []
      var added = try XCTUnwrap(alerts.first)
      added["fingerprint"] = "00000000000000ff"
      added["name"] = "LiveUpdateArrived"
      added["severity"] = "info"
      if var labels = added["labels"] as? [String: Any] {
        labels["alertname"] = "LiveUpdateArrived"
        labels["severity"] = "info"
        added["labels"] = labels
      }
      alerts.append(added)
      body["alerts"] = alerts
    }
  }

  /// Waits for the app's 200 re-read of `/api/alerts` after a tick.
  @MainActor
  private static func expectAlertsRead(_ harness: MockHarness, file: StaticString = #filePath,
                                       line: UInt = #line) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while ContinuousClock.now < deadline {
      if try await harness.primary.recordedRequests().contains(where: { $0.operation == .alerts && $0.status == 200 }) {
        return
      }
      await Task.yield()
    }
    XCTFail("the app did not re-read the alerts after the tick", file: file, line: line)
  }

  /// The topmost Firing row that is on screen.
  @MainActor
  private static func firstVisibleRow(_ app: XCUIApplication, count: Int) -> XCUIElement? {
    (0..<count).map { app.element(Identifiers.alertsFiringRow($0)) }.first { $0.exists && $0.isHittable }
  }
}
