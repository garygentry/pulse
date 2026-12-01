import XCTest
import PulseKit
import PulseMock

/// Scroll-hitch measurements for every monitoring list at its contract cap. Runs only in the Performance plan
/// (Verify skips the class): on the oldest supported iPhone, Debug configuration, code coverage off. Each case's
/// baseline is set to 5.0 ms/s hitch time ratio in Xcode on that device; simulator numbers are not representative.
final class MonitoringScrollPerformanceTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
  }

  @MainActor private var harness: MockHarness?

  // MARK: Cases

  /// Alerts Firing at 1024 alerts.
  @MainActor
  func testFiringScroll() async throws {
    let app = try await launchMaxSize(.firing)
    measureScroll(app.collectionViews[Identifiers.alertsFiringList])
  }

  /// The Overview host grid at its host and service caps (the firing strip emptied, see `launchMaxSize`).
  @MainActor
  func testOverviewGridScroll() async throws {
    let app = try await launchMaxSize(.overviewGrid)
    measureScroll(Self.scrollView(app))
  }

  /// Estate Inventory at the 100-host / 300-service cap (`MonitoringUI.estateAtHostCap`).
  @MainActor
  func testInventoryScroll() async throws {
    let app = try await launchMaxSize(.inventory)
    measureScroll(Self.scrollView(app))
  }

  /// Estate Coverage, scrolled over the declared-versus-scraped rows.
  @MainActor
  func testDeclaredScrapedScroll() async throws {
    let app = try await launchMaxSize(.declaredScraped)
    measureScroll(Self.scrollView(app))
  }

  /// Estate Findings at 1024 findings.
  @MainActor
  func testFindingsScroll() async throws {
    let app = try await launchMaxSize(.findings)
    measureScroll(Self.scrollView(app))
  }

  /// Timeline lanes with max-size-lanes alert history.
  @MainActor
  func testTimelineLanesScroll() async throws {
    let app = try await launchMaxSize(.timelineLanes)
    measureScroll(Self.scrollView(app))
  }

  /// Timeline with max-size-intervals alert history, so the swimlane rows are full.
  @MainActor
  func testTimelineIntervalsScroll() async throws {
    let app = try await launchMaxSize(.timelineIntervals)
    measureScroll(Self.scrollView(app))
  }

  // MARK: Helpers

  private enum Surface {
    case firing, overviewGrid, inventory, declaredScraped, findings, timelineLanes, timelineIntervals
  }

  /// Starts a mock serving `max-size` for every view operation (plus the surface's alert-history scenario on the
  /// Timeline), launches the app live and navigates to `surface`.
  @MainActor
  private func launchMaxSize(_ surface: Surface, file: StaticString = #filePath,
                             line: UInt = #line) async throws -> XCUIApplication {
    let harness = try await MockHarness.start(self)
    self.harness = harness
    for operation in [MockOperation.overview, .alerts, .estate, .timeline] {
      try await harness.select(scenario: "max-size", for: operation)
    }
    switch surface {
    case .overviewGrid:
      // The max-size firing strip (a non-lazy list of every alert) sits above the grid; serve the max-size body
      // without alerts so the swipes scroll the grid at its host and service caps.
      try await harness.overrideBody(try MonitoringUI.edited(.overview, scenario: "max-size") { body in
        body["alerts"] = [Any]()
      }, for: .overview)
    case .inventory:
      // The max-size estate declares no hosts; serve it with the host and service caps filled.
      try await harness.overrideBody(try MonitoringUI.estateAtHostCap(), for: .estate)
    case .timelineLanes: try await harness.select(scenario: "max-size-lanes", for: .historyAlerts)
    case .timelineIntervals: try await harness.select(scenario: "max-size-intervals", for: .historyAlerts)
    default: break
    }
    let app = try await MonitoringUI.launchLive(harness)
    switch surface {
    case .firing:
      try MonitoringUI.showAlerts(app, file: file, line: line)
    case .overviewGrid:
      _ = MonitoringUI.reveal(app, Identifiers.overviewGrid, file: file, line: line)
    case .inventory:
      try MonitoringUI.showEstate(app, file: file, line: line)
    case .declaredScraped:
      try MonitoringUI.showEstate(app, tab: "Coverage", file: file, line: line)
      _ = MonitoringUI.reveal(app, Identifiers.estateDeclared(0), file: file, line: line)
    case .findings:
      try MonitoringUI.showEstate(app, tab: "Findings", file: file, line: line)
      MonitoringUI.expect(app, Identifiers.estateFindingsRow(0), timeout: 15, file: file, line: line)
    case .timelineLanes, .timelineIntervals:
      try MonitoringUI.showTimeline(app, file: file, line: line)
    }
    return app
  }

  /// The surface's scroll view: each of these surfaces is a single vertical scroll view under the section root.
  @MainActor
  private static func scrollView(_ app: XCUIApplication, file: StaticString = #filePath,
                                 line: UInt = #line) -> XCUIElement {
    let view = app.scrollViews.firstMatch
    XCTAssertTrue(view.waitForExistence(timeout: 10), "no scroll view on screen", file: file, line: line)
    return view
  }

  /// Measures the deceleration of a fast upward swipe over `list`, five times, swiping back down outside the
  /// measured part of each iteration.
  @MainActor
  private func measureScroll(_ list: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(list.waitForExistence(timeout: 10), "the list to scroll is missing", file: file, line: line)
    let options = XCTMeasureOptions()
    options.invocationOptions = [.manuallyStop]
    options.iterationCount = 5
    measure(metrics: [XCTOSSignpostMetric.scrollDecelerationMetric], options: options) {
      list.swipeUp(velocity: .fast)
      stopMeasuring()
      list.swipeDown(velocity: .fast)
    }
  }
}
