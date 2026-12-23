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
  private static let hostDownName = "HostDown"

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
    let app = try XCTUnwrap(self.app, "the app was not launched")
    try await worstOf(Self.runs, name: "detail write") {
      try await self.timeDetailAck(app, harness, expecting: "Acknowledged by Example Operator",
                                   afterSend: { try await harness.overrideBody(acknowledged, for: .alerts) })
    }
  }

  /// Acknowledge from detail with a 6 s server: the timed-out line within 5 s.
  @MainActor
  func testDetailWriteTimedOut() async throws {
    let harness = try await launchPushServer(latency: "latency:6000")
    let copy = try WriteCopy.english("detail.outcome.timedOut")
    let app = try XCTUnwrap(self.app, "the app was not launched")
    try await worstOf(Self.runs, name: "detail write timed out") {
      try await self.timeDetailAck(app, harness, expecting: copy, afterSend: {})
    }
  }

  // MARK: Notification action

  /// `PULSE_ACK` injected on the `firing-critical` push with a 3 s server: the notification is replaced in place with
  /// "Acknowledged by you" within 5 s of the mock's receipt of the ack. The applied text is asserted explicitly, so
  /// the timed-out notice can never pass. The in-app time before the send is bounded in virtual time by the action
  /// responder's unit tests (the deadline counts from the response's receipt).
  @MainActor
  func testAction() async throws {
    let harness = try await startActionMock()
    let applied = try WriteCopy.english("notification.notice.appliedAcknowledged")
    try await worstOf(Self.runs, name: "notification action") {
      try await self.timeAction(harness, latency: "latency:3000", title: NotificationsUI.firingCriticalTitle,
                                body: applied, passive: true)
    }
  }

  /// The same action with a 6 s server: the timed-out failure notice within 5 s of the mock's receipt.
  @MainActor
  func testActionTimedOut() async throws {
    let harness = try await startActionMock()
    let title = "\(NotificationsUI.firingCriticalTitle), \(try WriteCopy.english("notification.action.acknowledge"))"
    let body = try WriteCopy.english("detail.outcome.timedOut")
    try await worstOf(Self.runs, name: "notification action timed out") {
      try await self.timeAction(harness, latency: "latency:6000", title: title, body: body, passive: false)
    }
  }

  // MARK: Live Activity

  /// Acknowledge on the followed alert's Live Activity with a 3 s server: the "Acknowledged by you" notice within 5 s.
  /// The applied text is asserted explicitly, so the timed-out notice can never pass.
  @MainActor
  func testLiveActivityAck() async throws {
    let harness = try await followForActivityAck(latency: "latency:3000")
    let applied = try WriteCopy.english("notification.notice.appliedAcknowledged")
    try await worstOf(Self.runs, name: "live activity ack") {
      try await self.timeActivityAck(harness, title: Self.hostDownName, body: applied)
    }
  }

  /// The same button with a 6 s server: the timed-out failure notice within 5 s.
  @MainActor
  func testLiveActivityAckTimedOut() async throws {
    let harness = try await followForActivityAck(latency: "latency:6000")
    let title = "\(Self.hostDownName), \(try WriteCopy.english("notification.action.acknowledge"))"
    let body = try WriteCopy.english("detail.outcome.timedOut")
    try await worstOf(Self.runs, name: "live activity ack timed out") {
      try await self.timeActivityAck(harness, title: title, body: body)
    }
  }

  // MARK: Helpers

  /// The app launched by `launchPushServer`, kept so each run can reopen detail (a relaunch).
  private var app: XCUIApplication?

  /// Runs `run` `count` times and asserts the worst duration is within the budget.
  @MainActor
  private func worstOf(_ count: Int, name: String,
                       _ run: () async throws -> Duration) async throws {
    var durations: [Duration] = []
    for _ in 0..<count { durations.append(try await run()) }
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

  /// A push-capable mock with control routes and writes available, for the notification-action cases.
  @MainActor
  private func startActionMock() async throws -> MockHarness {
    let harness = try await MockHarness.start(
      self, configuration: .init(controlRoutes: true, pushCapability: true, writes: .available))
    NotificationsScreens.clearPushState(after: self, using: harness)
    return harness
  }

  /// One action run: clear Notification Center, launch with `PULSE_ACK` injected on `firing-critical`, and time from
  /// the mock's receipt of the ack to a Pulse notification (banner or Notification Center cell) whose label carries
  /// `title` and `body`. A `passive` notice (the in-place re-post) shows no banner of its own: it is read from the
  /// fixture's banner, which updates in place while on screen, or from Notification Center once that banner has gone.
  /// An active notice (a failure) is read from its own banner.
  @MainActor
  private func timeAction(_ harness: MockHarness, latency: String, title: String, body: String,
                          passive: Bool) async throws -> Duration {
    NotificationsUI.clearDelivered(XCUIApplication())
    NotificationsUI.closeNotificationCenter()
    harness.clearRecordedRequests()
    var configuration = LaunchConfiguration(mockServers: harness.mocks.map(\.baseURL))
    configuration.seedPushStatus = "on"
    configuration.stubAPNsToken = NotificationsUI.placeholderAPNsToken
    configuration.stubNotificationPermission = "granted"
    configuration.debugWrites = ["available", latency]
    configuration.injectAction = (fixture: "firing-critical", action: "PULSE_ACK", text: nil)
    let app = AppLauncher.launch(configuration)

    // The injector posts with the real system authorization: answer its prompt without a fixed wait.
    var record: MockRequestRecord?
    let sendDeadline = ContinuousClock.now + .seconds(45)
    while record == nil, ContinuousClock.now < sendDeadline {
      record = try await harness.primary.recordedRequests().first { $0.operation == .acknowledge }
      if record == nil {
        NotificationsUI.allowIfPrompted(timeout: 0)
        try await Task.sleep(for: .milliseconds(100))
      }
    }
    let sent = try XCTUnwrap(record, "the action sent no ack").receivedAt

    let notice = NotificationsUI.springboard.descendants(matching: .any).matching(NSPredicate(
      format: "(identifier == %@ OR identifier == %@) AND label CONTAINS %@ AND label CONTAINS %@",
      "NotificationShortLookView", "ListCell", title, body)).firstMatch
    let fixtureBanner = NotificationsUI.banner(titled: NotificationsUI.firingCriticalTitle)
    var openedCenter = false
    var sawBanner = false
    var shownAt: ContinuousClock.Instant?
    while ContinuousClock.now - sent < .seconds(15) {
      if notice.exists { shownAt = .now; break }
      // The in-place re-post updates the fixture's banner while it is on screen. Once that banner has come and
      // gone, the re-post is only in Notification Center. A swipe from the top while the banner shows would expand
      // it, and the banner may not be up yet on the first probes.
      // Each Springboard query is a full snapshot (about 0.5 s), so the active path asks nothing else.
      if passive, !openedCenter {
        let bannerShown = fixtureBanner.exists
        sawBanner = sawBanner || bannerShown
        if !bannerShown, sawBanner || ContinuousClock.now - sent > .seconds(6) {
          NotificationsUI.openNotificationCenter()
          openedCenter = true
        }
      }
      try await Task.sleep(for: .milliseconds(50))
    }
    NotificationsUI.closeNotificationCenter()
    let shown = try XCTUnwrap(shownAt, "no notification '\(title)' / '\(body)' after the ack")
    let acks = try await harness.primary.recordedRequests().filter { $0.operation == .acknowledge }
    XCTAssertEqual(acks.count, 1, "ack requests in one run")
    app.terminate()
    return shown - sent
  }

  /// Follows the firing alert against a mock with `latency`, and makes sure the system lets Pulse post notices.
  @MainActor
  private func followForActivityAck(latency: String) async throws -> MockHarness {
    let (harness, app) = try await LiveActivityUI.launch(self, debugWrites: ["available", latency])
    // The launch stubs the app's own permission, but a notice needs the real one. The debug notification asks for it.
    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted(timeout: 5)
    try LiveActivityUI.follow(Self.hostDown, in: app)
    return harness
  }

  /// One activity run: clear Notification Center, tap the activity's Acknowledge on the cover sheet, and time to a
  /// Pulse notification there whose label carries `title` and `body`.
  ///
  /// The clock starts at the mock's receipt of the ack, as in every case here, which is within milliseconds of the
  /// intent's `perform()`. It does NOT cover the time from the tap to `perform()`: the system starts a process of its
  /// own to run the intent, about 3 s on the simulator, before any app code runs. The printed line reports that part.
  ///
  /// The mock keeps serving the alert as firing, so the activity offers Acknowledge again for the next run.
  @MainActor
  private func timeActivityAck(_ harness: MockHarness, title: String, body: String) async throws -> Duration {
    NotificationsUI.clearDelivered(XCUIApplication())
    harness.clearRecordedRequests()
    LiveActivityUI.showCoverSheet()
    LiveActivityUI.expectActivity([Self.hostDownName])
    let acknowledge = LiveActivityUI.activityButton("Acknowledge \(Self.hostDownName)")
    XCTAssertTrue(acknowledge.waitForExistence(timeout: 10), "the activity offers no Acknowledge")
    let beforeTap = ContinuousClock.now
    acknowledge.tap()
    let afterTap = ContinuousClock.now

    let notice = NotificationsUI.springboard.descendants(matching: .any).matching(NSPredicate(
      format: "(identifier == %@ OR identifier == %@) AND label CONTAINS %@ AND label CONTAINS %@",
      "NotificationShortLookView", "ListCell", title, body)).firstMatch
    var shownAt: ContinuousClock.Instant?
    while ContinuousClock.now - afterTap < .seconds(15) {
      // No sleep between probes: each is a Springboard snapshot (about 0.1 s), which already paces the loop, and the
      // system takes about 0.4 s of the budget to deliver the timed-out notice.
      if notice.exists { shownAt = .now; break }
    }
    let shown = try XCTUnwrap(shownAt, "no notification '\(title)' / '\(body)' after the tap")
    let acks = try await harness.primary.recordedRequests().filter { $0.operation == .acknowledge }
    XCTAssertEqual(acks.count, 1, "ack requests in one run")
    let sent = try XCTUnwrap(acks.first).receivedAt
    print("perf live activity ack: tap took \(afterTap - beforeTap), receipt \(sent - beforeTap) after its start,",
          "notice \(shown - beforeTap) after its start, \(shown - sent) after the receipt")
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
