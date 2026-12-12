import XCTest
import PulseKit
import PulseMock

/// Timing budgets for notifications against the mock (P-1..P-5, P-2b). Each case runs once and every budget is an
/// `XCTAssertLessThan` on a `ContinuousClock` duration; there are no `measure {}` baselines. Waits use fixed, generous
/// timeouts so a miss fails as a budget breach rather than a hang. A breach is investigated, never widened.
///
/// Clock anchors. The running tap (P-1) is timed from the moment `tap()` returns (XCUITest's tap synthesis and
/// Springboard idle wait are not the app's) until the destination element appears. The cold taps (P-2, P-2b) are
/// timed app-side, from the delegate's `didReceive` to the destination appearing: the Debug app measures that span
/// with its own `ContinuousClock` and writes it to a file in the simulator's shared directory, because Springboard's
/// launch of the terminated app is not the app's share. The test waits for that file without querying the app: an
/// accessibility query snapshots the tree on the app's main thread, and during launch that delays the very hold
/// expiry being timed. Only then does it check that the tap landed on the right destination.
///
/// Every case starts a push-capable mock and, except the enable case, launches seeded on with the stub APNs token and
/// granted permission. Posted notifications use the real system authorization, so Springboard's prompt is answered.
final class NotificationsPerformanceTests: XCTestCase {
  /// Budgets, as specified: a tap on a running app, a cold tap (also with the readiness hold expired), the badge
  /// correction after an activation, and enabling push.
  private static let runningTapBudget: Duration = .seconds(1)
  private static let coldTapBudget: Duration = .seconds(2)
  private static let badgeBudget: Duration = .seconds(5)
  private static let enableBudget: Duration = .seconds(10)
  /// At most this many PUTs and alerts reads per activation.
  private static let requestsPerActivation = 1
  /// Destination kinds the Debug app records: alert detail, and the payload-only sheet by its label identifier.
  private static let alertDetailKind = "alertDetail"
  private static let unreachableSheetKind = Identifiers.payloadOnlyLabelUnreachable

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 240
    // Notification Center and its delivered notifications persist across tests and launches.
    await MainActor.run { NotificationsUI.clearDelivered(XCUIApplication()) }
  }

  // MARK: P-1

  /// From the tap on a running app's banner to the live alert detail: under 1 s.
  @MainActor
  func testTapRunningWithinOneSecond() async throws {
    let (_, app) = try await launchSeeded()
    try app.sectionTab("settings").tap()
    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical")
    NotificationsUI.allowIfPrompted()
    let banner = NotificationsUI.banner(titled: NotificationsUI.firingCriticalTitle)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical")

    let destination = TapDestination.alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint,
                                                 title: NotificationsUI.firingCriticalTitle)
    let landed = landedElement(destination, in: app)
    let point = screenPoint(of: banner)

    let clock = ContinuousClock()
    point.tap()
    let start = clock.now   // the clock starts when tap() returns
    let shown = appears(landed, within: .seconds(5))
    let elapsed = clock.now - start
    XCTAssertTrue(shown, "the running tap did not reach alert detail")
    assertLanded(on: destination, in: app, timeout: 5)
    print("perf P-1 running tap (from tap() return): \(elapsed)")
    XCTAssertLessThan(elapsed, Self.runningTapBudget, "REQ-PERF-01 running tap took \(elapsed)")
  }

  // MARK: P-2

  /// From the tap on a terminated app's Notification Center cell to the destination: the alert detail, or the
  /// payload-only "Server unreachable" sheet when the tap readiness hold expired first. Under 2 s.
  @MainActor
  func testTapColdWithinTwoSeconds() async throws {
    let (_, app) = try await launchSeeded { config in
      config.stickyArguments = true
      config.injectNotifications = ["firing-critical"]
    }
    NotificationsUI.allowIfPrompted()
    _ = NotificationsUI.banner(titled: NotificationsUI.firingCriticalTitle).waitForExistence(timeout: 10)

    let timing = try TapTimingFile()
    try coldTap(app, title: NotificationsUI.firingCriticalTitle)
    // The app times the first destination it showed: the payload-only sheet may come first and then hand off to
    // alert detail once the server is live (either is a valid landing), so the tap ends on alert detail.
    let (kind, span) = try timing.span(expecting: [Self.alertDetailKind, Self.unreachableSheetKind])
    assertLanded(on: .alertDetail(fingerprint: NotificationsUI.firingCriticalFingerprint,
                                  title: NotificationsUI.firingCriticalTitle), in: app, timeout: 20)
    print("perf P-2 cold tap (app-side didReceive to \(kind)): \(span)")
    XCTAssertLessThan(span, Self.coldTapBudget, "REQ-PERF-01 cold tap took \(span) app-side")
  }

  // MARK: P-2b

  /// As P-2, but notifications start-up is delayed 2 s before readiness, so the 1.5 s tap readiness hold expires
  /// and the tap lands on the payload-only "Server unreachable" sheet. Under 2 s from the tap.
  @MainActor
  func testTapColdHoldExpiredWithinTwoSeconds() async throws {
    let (_, app) = try await launchSeeded { config in
      config.stickyArguments = true
      config.injectNotifications = ["firing-critical"]
      config.delayNotificationsStartMs = 2000
    }
    NotificationsUI.allowIfPrompted()
    _ = NotificationsUI.banner(titled: NotificationsUI.firingCriticalTitle).waitForExistence(timeout: 10)

    let timing = try TapTimingFile()
    try coldTap(app, title: NotificationsUI.firingCriticalTitle)
    // The hold expires during the start-up delay, so the tap must land payload-only, never on alert detail.
    let (_, span) = try timing.span(expecting: [Self.unreachableSheetKind])
    assertLanded(on: .payloadOnly(label: .unreachable), in: app, timeout: 5)
    print("perf P-2b cold tap, hold expired (app-side didReceive to payload-only): \(span)")
    XCTAssertLessThan(span, Self.coldTapBudget, "REQ-PERF-01 hold-expired cold tap took \(span) app-side")
  }

  // MARK: P-3

  /// From `app.activate()` after a background period to the recorded alerts read: under 5 s. The icon badge then
  /// equals the number of firing alerts in the served body.
  @MainActor
  func testBadgeCorrectedWithinFiveSeconds() async throws {
    let (harness, app) = try await launchSeeded()
    try app.sectionTab("settings").tap()

    // Every alert firing: a count that differs from the launch body's, so the badge must be corrected.
    var firing = 0
    let body = try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        alert["state"] = "firing"
        firing += 1
      }
    }
    XCTAssertGreaterThan(firing, 2, "the edited body must change the firing count")
    try await harness.overrideBody(body, for: .alerts)

    sendToBackground(app)
    harness.clearRecordedRequests()
    let clock = ContinuousClock()
    let start = clock.now
    app.activate()
    let read = try await harness.waitForRequest(.alerts, timeout: 10)
    let elapsed = clock.now - start
    print("perf P-3 activation to alerts read: \(elapsed)")
    XCTAssertNotNil(read, "no alerts read after the activation")
    XCTAssertLessThan(elapsed, Self.badgeBudget, "REQ-PERF-02 alerts read took \(elapsed)")

    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
    XCUIDevice.shared.press(.home)
    let icon = NotificationsUI.springboard.icons[NotificationsUI.appIconName]
    XCTAssertTrue(icon.waitForExistence(timeout: 10), "no app icon on the Home Screen")
    let corrected = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      NotificationsUI.badgeValue(icon.value as? String) == firing
    }, object: nil)
    let result = await XCTWaiter().fulfillment(of: [corrected], timeout: 10)
    XCTAssertEqual(result, .completed,
                   "the icon badge is \(String(describing: icon.value)), expected \(firing)")
  }

  // MARK: P-4

  /// From the tap on Confirm in the enable sheet to the redeemed result: under 10 s.
  @MainActor
  func testEnableWithinTenSeconds() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: harness.primary, in: harness))
    XCTAssertTrue(app.element(Identifiers.pairingEnable).waitForExistence(timeout: 15), "no enable confirmation")
    let confirm = app.buttons[Identifiers.pairingConfirm]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the confirmation has no Confirm")
    let redeemed = app.element(Identifiers.pairingResult("redeemed"))

    let clock = ContinuousClock()
    let start = clock.now
    confirm.tap()
    let shown = appears(redeemed, within: .seconds(20))
    let elapsed = clock.now - start
    print("perf P-4 enable: \(elapsed)")
    XCTAssertTrue(shown, "no redeemed result")
    XCTAssertLessThan(elapsed, Self.enableBudget, "REQ-PERF-03 enable took \(elapsed)")
  }

  // MARK: P-5

  /// Three background/activate cycles send at most one PUT and at most one alerts read each. With the PUT held
  /// (`timeout` scenario), the tab bar still responds.
  @MainActor
  func testOneRequestPerActivation() async throws {
    let (harness, app) = try await launchSeeded()
    try app.sectionTab("settings").tap()
    // Let the launch's own requests land before counting.
    _ = try await harness.waitForRequest(.alerts, timeout: 10)

    for cycle in 1...3 {
      sendToBackground(app)
      harness.clearRecordedRequests()
      app.activate()
      XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "cycle \(cycle): not foreground")
      // Give the activation's requests time to arrive: wait for a second alerts read, which must not come.
      _ = try await harness.waitForRequest(.alerts, timeout: 5)
      _ = try await waitForCount(harness, .alerts, above: Self.requestsPerActivation, timeout: 3)
      let records = try await harness.primary.recordedRequests()
      let puts = records.filter { $0.operation == .deviceRegister }.count
      let reads = records.filter { $0.operation == .alerts }.count
      print("perf P-5 cycle \(cycle): \(puts) PUT, \(reads) alerts read")
      XCTAssertLessThanOrEqual(puts, Self.requestsPerActivation, "cycle \(cycle): \(puts) PUTs")
      XCTAssertLessThanOrEqual(reads, Self.requestsPerActivation, "cycle \(cycle): \(reads) alerts reads")
    }

    // Hold a PUT: a preference change sends one, and the mock holds the reply past the client's timeout.
    try await harness.select(scenario: "timeout", for: .deviceRegister)
    harness.clearRecordedRequests()
    try app.sectionTab("settings").tap()
    let info = MonitoringUI.reveal(app, Identifiers.notificationsPref("info"))
    let toggle = info.switches.firstMatch.exists ? info.switches.firstMatch : info
    toggle.tap()
    let held = try await harness.waitForPush(.deviceRegister, timeout: 5)
    XCTAssertNotNil(held, "the preference change sent no PUT")

    try app.sectionTab("overview").tap()
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 5),
                  "the Overview tab did not respond while the PUT was held")
    try app.sectionTab("settings").tap()
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForNonExistence(timeout: 5),
                  "the Settings tab did not respond while the PUT was held")
    let records = try await harness.primary.recordedRequests()
    XCTAssertLessThanOrEqual(records.filter { $0.operation == .deviceRegister }.count,
                             Self.requestsPerActivation, "the held preference change sent more than one PUT")
  }

  // MARK: Helpers

  /// Starts a push-capable mock and launches seeded on with the stub token and granted permission. The served
  /// `typical` alerts rename the alert the push payloads target to the fixture title, so alert detail shows it.
  @MainActor
  private func launchSeeded(file: StaticString = #filePath, line: UInt = #line,
                            _ configure: (inout LaunchConfiguration) -> Void = { _ in })
    async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    let body = try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        guard alert["fingerprint"] as? String == NotificationsUI.firingCriticalFingerprint else { return }
        alert["name"] = NotificationsUI.firingCriticalTitle
        var labels = alert["labels"] as? [String: Any] ?? [:]
        labels["alertname"] = NotificationsUI.firingCriticalTitle
        alert["labels"] = labels
      }
    }
    try await harness.overrideBody(body, for: .alerts)
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      configure(&config)
    }, file: file, line: line)
    return (harness, app)
  }

  /// Terminates the app, opens Notification Center and taps the cell titled `title` through its Open swipe action
  /// (a plain cell tap never reaches the app on this simulator).
  @MainActor
  private func coldTap(_ app: XCUIApplication, title: String,
                       file: StaticString = #filePath, line: UInt = #line) throws {
    app.terminate()
    XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "the app did not terminate", file: file, line: line)
    let cell = NotificationsUI.notificationCenterCell(titled: title)
    XCTAssertTrue(cell.waitForExistence(timeout: 10), "no Notification Center cell for \(title)",
                  file: file, line: line)
    for _ in 0..<2 {
      NotificationsUI.openNotificationCenter()
      NotificationsUI.reveal(cell)
      let platter = cell.descendants(matching: .button)["ShortLook.Platter.Content.Seamless"]
      let target = platter.exists ? platter : cell
      let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
      _ = XCTWaiter().wait(for: [hittable], timeout: 3)
      guard target.exists else { break }
      let origin = target.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
      origin.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: 120, dy: 0)),
                   withVelocity: 300, thenHoldForDuration: 0.1)
      let open = NotificationsUI.springboard.buttons.matching(identifier: "swipe-action-button-identifier")
        .matching(NSPredicate(format: "label == 'Open'")).firstMatch
      guard open.waitForExistence(timeout: 3) else { continue }
      open.tap()
      return
    }
    XCTFail("the Open action never appeared on the \(title) cell", file: file, line: line)
    throw ColdTapFailed()
  }

  private struct ColdTapFailed: Error {}

  /// The element whose appearance stops a tap measurement: the alert detail's name showing the fixture title, or the
  /// payload-only label. `assertLanded` then checks the full destination contract outside the timed region, so its
  /// extra queries do not count against the budget.
  @MainActor
  private func landedElement(_ destination: TapDestination, in app: XCUIApplication) -> XCUIElement {
    switch destination {
    case .alertDetail(_, let title):
      app.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                           Identifiers.alertDetailName, title)).firstMatch
    case .payloadOnly:
      destination.element(in: app)
    }
  }

  /// The Debug app's tap timing file, `<kind> <milliseconds>[ <mark>=<milliseconds>…]`, written once per launch when
  /// the first destination after `didReceive` appears. Creating one deletes any earlier file, so create it before the
  /// tap. `span` waits on directory change events, never on the app, so the timed launch runs unobserved.
  private struct TapTimingFile {
    let directory: URL
    let url: URL

    init(file: StaticString = #filePath, line: UInt = #line) throws {
      let shared = try XCTUnwrap(ProcessInfo.processInfo.environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"],
                                 "the tap timing file needs a simulator", file: file, line: line)
      directory = URL(fileURLWithPath: shared).appendingPathComponent("tmp", isDirectory: true)
      url = directory.appendingPathComponent("PulseDebugTapTiming.txt")
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try? FileManager.default.removeItem(at: url)
    }

    private var contents: String? {
      guard let text = try? String(contentsOf: url, encoding: .utf8), !text.isEmpty else { return nil }
      return text
    }

    /// Waits up to 20 s for the file, then returns its span; the recorded kind must be one of `kinds`.
    func span(expecting kinds: Set<String>, file: StaticString = #filePath, line: UInt = #line)
      throws -> (kind: String, span: Duration) {
      let written = XCTestExpectation(description: "tap timing written")
      let descriptor = open(directory.path, O_EVTONLY)
      XCTAssertGreaterThanOrEqual(descriptor, 0, "cannot watch \(directory.path)", file: file, line: line)
      let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: .write,
                                                             queue: .global())
      let once = OnceFlag()
      let check = { [self] in if contents != nil, once.claim() { written.fulfill() } }
      source.setEventHandler(handler: check)
      source.setCancelHandler { close(descriptor) }
      source.resume()
      check()
      let result = XCTWaiter().wait(for: [written], timeout: 20)
      source.cancel()
      XCTAssertEqual(result, .completed, "the app recorded no tap timing", file: file, line: line)

      let value = contents ?? ""
      print("perf app-side tap timing: \(value)")
      let parts = value.split(separator: " ")
      let ms = try XCTUnwrap(parts.count >= 2 ? Int(parts[1]) : nil, "unreadable tap timing \(value)",
                             file: file, line: line)
      let kind = String(parts[0])
      XCTAssertTrue(kinds.contains(kind), "the app timed destination \(kind), expected one of \(kinds)",
                    file: file, line: line)
      return (kind, .milliseconds(ms))
    }
  }

  /// Lets exactly one caller through, from any thread.
  private final class OnceFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var claimed = false
    func claim() -> Bool { lock.withLock { defer { claimed = true }; return !claimed } }
  }

  /// Polls `element.exists` back to back until it is true or `limit` passes. `waitForExistence` checks only about
  /// once a second, which would add up to a second to every measurement.
  @MainActor
  private func appears(_ element: XCUIElement, within limit: Duration) -> Bool {
    let deadline = ContinuousClock.now + limit
    repeat {
      if element.exists { return true }
    } while ContinuousClock.now < deadline
    return false
  }

  /// A Springboard coordinate at the centre of `element`, resolved now, so the timed tap does not re-resolve it.
  @MainActor
  private func screenPoint(of element: XCUIElement) -> XCUICoordinate {
    let frame = element.frame
    return NotificationsUI.springboard.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: frame.midX, dy: frame.midY))
  }

  /// Sends the app Home and waits until it leaves the foreground.
  @MainActor
  private func sendToBackground(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCUIDevice.shared.press(.home)
    let left = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in app.state != .runningForeground },
                                         object: nil)
    XCTAssertEqual(XCTWaiter().wait(for: [left], timeout: 10), .completed,
                   "the app did not leave the foreground", file: file, line: line)
  }

  /// Waits until the primary mock has recorded more than `count` requests for `operation`.
  /// - Returns: whether that happened within `timeout`.
  @MainActor
  private func waitForCount(_ harness: MockHarness, _ operation: ContractOperation, above count: Int,
                            timeout: TimeInterval) async throws -> Bool {
    let deadline = ContinuousClock.now + .seconds(timeout)
    while ContinuousClock.now < deadline {
      if try await harness.primary.recordedRequests().filter({ $0.operation == operation }).count > count {
        return true
      }
      await Task.yield()
    }
    return false
  }
}
