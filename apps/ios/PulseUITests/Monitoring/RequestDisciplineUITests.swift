import XCTest
import PulseKit
import PulseMock

/// What the app asks the server for: an idle minute on target detail stays conditional, history stops once the
/// detail is left, every request is a GET, and a current-view read failure is listed in Diagnostics.
final class RequestDisciplineUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 180
  }

  static let host001 = "host:host-001.example.net"
  static let viewOperations: Set<ContractOperation> = [.overview, .alerts, .estate, .timeline]
  static let historyOperations: Set<ContractOperation> = [.targetHistory, .estateHistory, .alertHistory, .checkHistory]

  /// Target detail open for 60 s with no identity change: view requests (if any) are answered 304 (one late
  /// first-display revalidation per view tolerated), and each visible chart is fetched at most once.
  @MainActor
  func testIdleMinuteWithChart() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try openDetailWithCharts(app, harness)

    harness.clearRecordedRequests()
    let deadline = ContinuousClock.now + .seconds(61)
    var records: [MockRequestRecord] = []
    while ContinuousClock.now < deadline {
      records = try await harness.primary.recordedRequests()
      if let problem = Self.violation(records) { XCTFail(problem); return }
      await Task.yield()
    }
    records = try await harness.primary.recordedRequests()
    XCTAssertNil(Self.violation(records))
    XCTAssertTrue(records.contains { $0.operation == .targetHistory },
                  "no chart refreshed in a minute: \(records.map(\.target))")
  }

  /// After navigating back from target detail, no history request is made for longer than the refresh interval.
  @MainActor
  func testNoHistoryAfterBack() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try openDetailWithCharts(app, harness)

    MonitoringUI.back(app)
    XCTAssertTrue(app.element(Identifiers.targetDetailRoot).waitForNonExistence(timeout: 5), "detail did not close")
    harness.clearRecordedRequests()
    let deadline = ContinuousClock.now + .seconds(65)
    while ContinuousClock.now < deadline {
      let history = try await harness.primary.recordedRequests().filter {
        $0.operation.map(Self.historyOperations.contains) ?? false
      }
      if !history.isEmpty { XCTFail("history requested after back: \(history.map(\.target))"); return }
      await Task.yield()
    }
  }

  /// Every request across the sections, details, charts and pull to refresh is a GET.
  @MainActor
  func testGetOnly() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showAlerts(app)
    try MonitoringUI.showAlerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    try MonitoringUI.showEstate(app, tab: "Coverage")
    try MonitoringUI.showTimeline(app)
    try openDetailWithCharts(app, harness)
    app.swipeDown(velocity: .fast)
    app.swipeDown(velocity: .fast)
    app.swipeDown(velocity: .fast)

    let records = try await harness.primary.recordedRequests()
    XCTAssertFalse(records.isEmpty, "no requests recorded")
    for operation in [ContractOperation.overview, .alerts, .estate, .timeline, .targetHistory, .alertHistory] {
      XCTAssertTrue(records.contains { $0.operation == operation }, "no \(operation.rawValue) request")
    }
    let others = records.filter { $0.method != "GET" }
    XCTAssertEqual(others.map { "\($0.method) \($0.target)" }, [], "non-GET requests")
  }

  /// A current-view read error (`error-invalid-request` for the estate) is listed under Diagnostics "Recent read
  /// failures".
  @MainActor
  func testReadFailureInDiagnostics() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.select(scenario: "error-invalid-request", for: .estate)
    let app = try await MonitoringUI.launchLive(harness)
    try app.sectionTab("estate").tap()
    MonitoringUI.expect(app, Identifiers.estateRoot)
    let record = try await harness.waitForRequest(.estate, timeout: 10)
    XCTAssertEqual(record?.status, 400, "the estate read was not answered with the selected error")

    try MonitoringUI.openDiagnosticsReadFailures(app)
    let row = MonitoringUI.expectReadFailure(app, prefix: Identifiers.diagnosticsReadFailure("view.estate"))
    XCTAssertEqual(row.identifier, Identifiers.diagnosticsReadFailure("view.estate"))
  }

  // MARK: Helpers

  /// Opens host-001's detail, brings the CPU and memory charts on screen and waits until their history was read.
  @MainActor
  private func openDetailWithCharts(_ app: XCUIApplication, _ harness: MockHarness,
                                    file: StaticString = #filePath, line: UInt = #line) throws {
    try MonitoringUI.deliver(app, "target?kind=host&id=\(Self.host001)", file: file, line: line)
    MonitoringUI.expect(app, Identifiers.targetDetailRoot, file: file, line: line)
    MonitoringUI.reveal(app, Identifiers.chart("host.cpu.utilization", "plot"), file: file, line: line)
    MonitoringUI.reveal(app, Identifiers.chart("host.memory.utilization", "plot"), file: file, line: line)
  }

  /// The first rule an idle window broke: a current-view request answered 200 (no identity change happened), more
  /// than one 304 for one view, or one chart (request path) fetched more than once.
  static func violation(_ records: [MockRequestRecord]) -> String? {
    var notModified: [ContractOperation: Int] = [:]
    var history: [String: Int] = [:]
    for record in records {
      guard let operation = record.operation else { continue }
      if viewOperations.contains(operation) {
        if record.status != 304 {
          return "\(operation.rawValue) answered \(record.status) with no identity change"
        }
        notModified[operation, default: 0] += 1
        if notModified[operation]! > 1 { return "\(operation.rawValue) revalidated more than once while idle" }
      } else if historyOperations.contains(operation) {
        let path = String(record.target.prefix { $0 != "?" })
        history[path, default: 0] += 1
        if history[path]! > 1 { return "chart \(path) fetched more than once in a minute" }
      }
    }
    return nil
  }
}
