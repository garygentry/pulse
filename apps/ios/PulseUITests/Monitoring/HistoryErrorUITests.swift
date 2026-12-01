import XCTest
import PulseKit
import PulseMock

/// History failures on target detail: every target-history error scenario confined to its own chart with the right
/// message and action, an unknown query omitting its chart, and the failure listed in Diagnostics.
///
/// Only the target-history error scenarios (and the single `bundle-error`) are reachable here: an override always
/// serves 200, so per-kind bundle messages and transport failures are covered by the unit suites instead.
final class HistoryErrorUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    // testEachCode walks every history error code in one launch.
    executionTimeAllowance = 300
  }

  static let host001 = "host:host-001.example.net"
  static let cpu = "host.cpu.utilization"
  static let memory = "host.memory.utilization"
  static let cpuOperation = MockOperation.historyTarget(query: cpu)

  /// What a failed chart offers.
  enum Action: Equatable { case retry, none, showRange(String) }

  /// The failure a target-history scenario produces: the code read back as the failure's value, its message and
  /// its action. `nil` for a scenario this table does not know, which fails the test so new codes are not skipped.
  static func expected(_ scenario: String, body: [String: Any]) -> (code: String, message: String, action: Action)? {
    let serverMessage = body["message"] as? String ?? ""
    switch scenario {
    case "error-history-limit-exceeded":
      return ("HISTORY_LIMIT_EXCEEDED", "The history result exceeded a safety limit.", .retry)
    case "error-source-timeout": return ("SOURCE_TIMEOUT", "The history request exceeded its deadline.", .retry)
    case "error-source-unavailable":
      return ("SOURCE_UNAVAILABLE", "The required upstream source is unavailable.", .retry)
    case "error-history-overloaded":
      return ("HISTORY_OVERLOADED", "History capacity is temporarily exhausted.", .none)
    case "error-history-cancelled": return ("HISTORY_CANCELLED", "The history request was cancelled.", .retry)
    case "error-model-changed":
      return ("MODEL_CHANGED", "The rendered estate changed while history was loading.", .retry)
    case "error-query-not-applicable":
      return ("QUERY_NOT_APPLICABLE", "The history query does not apply to this target.", .none)
    case "error-target-not-found": return ("TARGET_NOT_FOUND", "The requested target does not exist.", .none)
    // The chart starts at 7d (selected below), so the suggestion is the largest shorter offered range.
    case "error-range-unsupported":
      return ("RANGE_UNSUPPORTED", "The requested range is not supported for this query.", .showRange("24 hours"))
    case "error-invalid-request": return ("INTERNAL_ERROR", serverMessage, .retry)
    case "bundle-error": return ("INTERNAL_ERROR", "The rendered estate bundle is unavailable.", .retry)
    default: return nil
    }
  }

  /// The target-history error scenarios from contract/index.json, selected by operation; the unknown query is
  /// `testUnknownQueryNoChart`'s. Range-unsupported runs last because it changes the chart's range.
  nonisolated static func scenarios() throws -> [(scenario: String, body: [String: Any])] {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries().filter {
      $0.operation == ContractOperation.targetHistory.rawValue && $0.kind.known == .error
        && ($0.scenario.hasPrefix("error-") || $0.scenario == "bundle-error")
        && $0.scenario != "error-query-not-found"
    }
    let loaded: [(scenario: String, body: [String: Any])] = try entries.map { entry in
      let body = try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any] ?? [:]
      return (scenario: entry.scenario, body: body)
    }
    let last = "error-range-unsupported"
    return loaded.filter { $0.scenario != last } + loaded.filter { $0.scenario == last }
  }

  /// Every error code fails only the CPU chart, with its message and action; the memory chart still plots.
  @MainActor
  func testEachCode() async throws {
    let cases = try Self.scenarios()
    XCTAssertGreaterThanOrEqual(cases.count, 11, "too few target-history error scenarios: \(cases.map(\.scenario))")
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)

    for (scenario, body) in cases {
      let expected = try XCTUnwrap(Self.expected(scenario, body: body), "no expectation for \(scenario)")
      try await harness.select(scenario: scenario, for: Self.cpuOperation)
      try reopen(app)
      if scenario == "error-range-unsupported" {
        let range = app.segmentedControls[Identifiers.chart(Self.cpu, "range")]
        XCTAssertTrue(range.waitForExistence(timeout: 5), "the CPU chart has no range picker")
        range.buttons.element(boundBy: range.buttons.count - 1).tap()
      }
      try assertOnlyCPUFails(app, scenario: scenario, code: expected.code, message: expected.message,
                             action: expected.action)
    }

    // A malformed 200 body is a decoding failure: the generic "History unavailable" with Retry.
    try await harness.overrideBody(Data("x".utf8), for: Self.cpuOperation)
    try reopen(app)
    try assertOnlyCPUFails(app, scenario: "malformed body", code: "INTERNAL_ERROR", message: "History unavailable",
                           action: .retry)
  }

  /// `error-query-not-found` omits that chart and shows no failure.
  @MainActor
  func testUnknownQueryNoChart() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.select(scenario: "error-query-not-found", for: Self.cpuOperation)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.deliver(app, "target?kind=host&id=\(Self.host001)")
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)

    MonitoringUI.reveal(app, Identifiers.chart(Self.memory, "plot"))
    XCTAssertTrue(app.element(Identifiers.chart(Self.cpu)).waitForNonExistence(timeout: 10),
                  "the unknown query's chart is still shown")
    XCTAssertEqual(Self.failures(app), [], "an omitted chart shows a failure")
  }

  /// A history failure appears under Diagnostics "Recent read failures" as a history row.
  @MainActor
  func testDiagnosticsShowsFailure() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.select(scenario: "error-source-unavailable", for: Self.cpuOperation)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.deliver(app, "target?kind=host&id=\(Self.host001)")
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)
    MonitoringUI.reveal(app, Identifiers.chart(Self.cpu, "failure"))

    try MonitoringUI.openDiagnosticsReadFailures(app)
    let row = MonitoringUI.expectReadFailure(app, prefix: Identifiers.diagnosticsReadFailure("history."))
    XCTAssertEqual(row.identifier, Identifiers.diagnosticsReadFailure("history.\(Self.cpu)"))
  }

  // MARK: Helpers

  /// Leaves target detail when it is shown and opens it again in the running app, so the chart loaders fetch anew.
  @MainActor
  private func reopen(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
    if app.element(Identifiers.targetDetailRoot).exists {
      MonitoringUI.back(app, file: file, line: line)
      XCTAssertTrue(app.element(Identifiers.targetDetailRoot).waitForNonExistence(timeout: 5),
                    "target detail did not close", file: file, line: line)
    }
    try MonitoringUI.deliver(app, "target?kind=host&id=\(Self.host001)", file: file, line: line)
    MonitoringUI.expect(app, Identifiers.targetDetailRoot, file: file, line: line)
  }

  /// Asserts the CPU chart's failure (value = code, label containing `message`), its action, that the memory chart
  /// still plots and that no other chart in the hierarchy failed.
  @MainActor
  private func assertOnlyCPUFails(_ app: XCUIApplication, scenario: String, code: String, message: String,
                                  action: Action, file: StaticString = #filePath, line: UInt = #line) throws {
    let failure = MonitoringUI.reveal(app, app.element(Identifiers.chart(Self.cpu, "failure")),
                                      named: "\(scenario): \(Identifiers.chart(Self.cpu, "failure"))",
                                      file: file, line: line)
    MonitoringUI.expectMatch(failure, NSPredicate(format: "value == %@", code), file: file, line: line)
    if !message.isEmpty {
      XCTAssertTrue(failure.label.contains(message), "\(scenario): failure reads '\(failure.label)'",
                    file: file, line: line)
    }
    let retry = app.buttons[Identifiers.chart(Self.cpu, "retry")]
    let showRange = app.buttons[Identifiers.chart(Self.cpu, "showRange")]
    switch action {
    case .retry:
      XCTAssertTrue(retry.waitForExistence(timeout: 5), "\(scenario): no Retry", file: file, line: line)
      XCTAssertFalse(showRange.exists, "\(scenario): offers a range", file: file, line: line)
    case .none:
      XCTAssertFalse(retry.exists, "\(scenario): offers Retry", file: file, line: line)
      XCTAssertFalse(showRange.exists, "\(scenario): offers a range", file: file, line: line)
    case .showRange(let range):
      XCTAssertTrue(showRange.waitForExistence(timeout: 5), "\(scenario): no Show range", file: file, line: line)
      XCTAssertTrue(showRange.label.contains(range), "\(scenario): '\(showRange.label)'", file: file, line: line)
      XCTAssertFalse(retry.exists, "\(scenario): offers Retry", file: file, line: line)
    }
    let memory = MonitoringUI.reveal(app, app.element(Identifiers.chart(Self.memory, "plot")),
                                     named: "\(scenario): \(Identifiers.chart(Self.memory, "plot"))",
                                     file: file, line: line)
    XCTAssertTrue(memory.exists, file: file, line: line)
    let settled = Self.settledFailures(app)
    XCTAssertEqual(settled.last, [Identifiers.chart(Self.cpu, "failure")],
                   "\(scenario): other charts failed", file: file, line: line)
    XCTAssertTrue(settled.everSeen.subtracting([Identifiers.chart(Self.cpu, "failure")]).isEmpty,
                  "\(scenario): another chart failed while settling: \(settled.everSeen.sorted())",
                  file: file, line: line)
  }

  /// The failure set once it holds exactly the CPU failure, or the last set read before a 10 s deadline, together
  /// with every failure seen while waiting, so a failure on another chart that clears during the wait still fails
  /// the test. Revealing the memory chart can scroll the CPU chart out of the lazy stack, and an overloaded chart
  /// retries on its own, so the CPU failure is revealed again while it is missing.
  @MainActor
  static func settledFailures(_ app: XCUIApplication) -> (last: Set<String>, everSeen: Set<String>) {
    let wanted: Set<String> = [Identifiers.chart(cpu, "failure")]
    let deadline = ContinuousClock.now + .seconds(10)
    var seen = failures(app)
    var everSeen = seen
    while seen != wanted, ContinuousClock.now < deadline {
      if !seen.contains(Identifiers.chart(cpu, "failure")) {
        _ = app.element(Identifiers.chart(cpu, "failure")).waitForExistence(timeout: 1)
        if !app.element(Identifiers.chart(cpu, "failure")).exists { app.swipeDown() }
      }
      seen = failures(app)
      everSeen.formUnion(seen)
    }
    return (seen, everSeen)
  }

  /// The identifiers of every chart failure currently in the hierarchy.
  @MainActor
  static func failures(_ app: XCUIApplication) -> Set<String> {
    let query = app.descendants(matching: .any).matching(
      NSPredicate(format: "identifier BEGINSWITH %@ AND identifier ENDSWITH %@", "chart.", ".failure"))
    return Set(query.allElementsBoundByIndex.map(\.identifier))
  }
}
