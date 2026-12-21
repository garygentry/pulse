import XCTest
import PulseKit
import PulseMock

/// Timing budgets for phone writes against the mock: every write reaches its result inside 5 s. Each case runs three
/// times and asserts on the worst; there are no `measure {}` baselines. A breach is investigated, never widened.
///
/// Clock anchor. A run is timed with `ContinuousClock` from the moment the in-process mock received the write (its
/// `MockRequestRecord.receivedAt`, the tap's send) until the result text is on screen, polled every 100 ms. The
/// runner's own `tap()` waits for the app to go idle and would add XCUITest overhead that is not the app's.
///
/// Every case pairs the mock as the push server (push and control routes on, seeded on, stub APNs token, granted
/// permission) and sets the mock's reply latency through `-PulseDebugWrites latency:<ms>`.
final class GlanceWritePerformanceTests: XCTestCase {
  private static let budget: Duration = .seconds(5)
  private static let runs = 3
  private static let hostDown = "0000000000000001"

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 600
  }

  // MARK: Alert detail

  /// Acknowledge from detail with a 3 s server: the applied text ("Acknowledged by …", from the re-read) within 5 s.
  /// The applied text is asserted explicitly, so a timed-out line can never pass.
  @MainActor
  func testDetailWrite() async throws {
    let harness = try await launchPushServer(latency: "latency:3000")
    let acknowledged = try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        guard alert["fingerprint"] as? String == Self.hostDown else { return }
        alert["ack"] = ["at": "2026-01-01T00:01:00.000Z", "by": "Example Operator", "note": NSNull()] as [String: Any]
      }
    }
    try await worstOf(Self.runs, name: "detail write") { app in
      try await self.timeDetailAck(app, harness, expecting: "Acknowledged by Example Operator",
                                   afterSend: { try await harness.overrideBody(acknowledged, for: .alerts) })
    }
  }

  /// Acknowledge from detail with a 6 s server: the timed-out line within 5 s.
  @MainActor
  func testDetailWriteTimedOut() async throws {
    let harness = try await launchPushServer(latency: "latency:6000")
    let copy = try WriteCopy.english("detail.outcome.timedOut")
    try await worstOf(Self.runs, name: "detail write timed out") { app in
      try await self.timeDetailAck(app, harness, expecting: copy, afterSend: {})
    }
  }

  // MARK: Notification action

  // MARK: Live Activity

  // MARK: Helpers

  /// The app launched by `launchPushServer`, kept so each run can reopen detail (a relaunch).
  private var app: XCUIApplication?

  /// Runs `run` `count` times and asserts the worst duration is within the budget.
  @MainActor
  private func worstOf(_ count: Int, name: String,
                       _ run: (XCUIApplication) async throws -> Duration) async throws {
    let app = try XCTUnwrap(app, "the app was not launched")
    var durations: [Duration] = []
    for _ in 0..<count { durations.append(try await run(app)) }
    let worst = try XCTUnwrap(durations.max())
    print("perf \(name) (from the mock's receipt, \(count) runs): \(durations), worst \(worst)")
    XCTAssertLessThanOrEqual(worst, Self.budget, "\(name) took \(worst) at worst (runs: \(durations))")
  }

  /// One run: reset the served alerts, open detail, tap Acknowledge, and time from the mock's receipt of the ack to
  /// `glance.write.ack.status` containing `expected`.
  @MainActor
  private func timeDetailAck(_ app: XCUIApplication, _ harness: MockHarness, expecting expected: String,
                             afterSend: () async throws -> Void) async throws -> Duration {
    try await harness.overrideBody(nil, for: .alerts)
    harness.clearRecordedRequests()
    // Opening the route relaunches the app, which re-applies `-PulseDebugWrites` (and its latency) on the mock.
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.ack").tap()

    let record = try await harness.waitForRequest(.acknowledge, timeout: 5)
    let sent = try XCTUnwrap(record, "no ack request").receivedAt
    try await afterSend()
    let status = app.element("glance.write.ack.status")
    var shownAt: ContinuousClock.Instant?
    while ContinuousClock.now - sent < .seconds(15) {
      if status.exists, status.label.contains(expected) { shownAt = .now; break }
      try await Task.sleep(for: .milliseconds(100))
    }
    let shown = try XCTUnwrap(shownAt, "'\(expected)' never appeared; status is '\(status.label)'")
    let requests = try await harness.primary.recordedRequests().filter { $0.operation == .acknowledge }
    XCTAssertEqual(requests.count, 1, "ack requests in one run")
    return shown - sent
  }

  /// A push-capable mock with control routes, paired as the push server, with `-PulseDebugWrites available` and
  /// `latency`.
  @MainActor
  private func launchPushServer(latency: String) async throws -> MockHarness {
    let harness = try await MockHarness.start(
      self, configuration: .init(controlRoutes: true, pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = ["available", latency]
    }
    return harness
  }
}
