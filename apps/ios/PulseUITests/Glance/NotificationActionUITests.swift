import XCTest
import PulseKit
import PulseMock

/// Writes from notification actions: the action's availability, Acknowledge and Silence 1 h applied in place, and the
/// failure notices (rationale rule, denial, unreachable).
///
/// The simulator cannot long-press a banner reliably, so every action is delivered by `-PulseDebugInjectAction`: the
/// Debug app posts the push fixture as a local notification after start-up and hands the action to the same delegate
/// path a tapped action takes. Assertions read the delivered (or replaced) notification from Springboard and the
/// requests the mock recorded. The fixture `firing-critical` carries `pulse.alert.name` and `pulse.alert.scope`.
///
/// Registered categories have no debug surface, so availability is proven by the injected Acknowledge's outcome:
/// applied when writes are available, a denial notice with no write otherwise.
final class NotificationActionUITests: XCTestCase {
  private static let fixture = "firing-critical"
  private static let alertTitle = NotificationsUI.firingCriticalTitle
  /// The body of the `firing-critical` fixture, which an in-place re-post replaces.
  private static let firingBody = "Firing on host-001.example.net"
  private static let reason = "Planned maintenance on the host"

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 240
    // Notification Center persists across tests and launches.
    await MainActor.run { NotificationsUI.clearDelivered(XCUIApplication()) }
  }

  // MARK: Availability

  /// Available: Acknowledge is applied. A server denial, and a server without the `writes` capability: the injected
  /// Acknowledge yields the denial's notice and nothing is sent.
  @MainActor
  func testActionsFollowAvailability() async throws {
    executionTimeAllowance = 600

    do { // writes available
      let (harness, app) = try await launch(action: "PULSE_ACK", writes: .available, debugWrites: ["available"])
      try await expectNotice(body: try WriteCopy.english("notification.notice.appliedAcknowledged"),
                             title: Self.alertTitle)
      try await assertMutations(harness, operation: .acknowledge, count: 1)
      app.terminate()
    }

    do { // a server denial
      let (harness, app) = try await launch(action: "PULSE_ACK", writes: .available,
                                            debugWrites: ["denied:capability-false"])
      let body = try WriteCopy.english("detail.denial.writesUnavailable %@", Self.nickname(harness))
      try await expectNotice(body: body, title: try Self.title("notification.notice.title.ack %@"))
      try await assertNoMutations(harness)
      app.terminate()
    }

    do { // no `writes` capability (the mock's default write mode)
      let (harness, app) = try await launch(action: "PULSE_ACK", writes: .unsupported, debugWrites: [])
      let body = try WriteCopy.english("detail.denial.unsupported %@", Self.nickname(harness))
      try await expectNotice(body: body, title: try Self.title("notification.notice.title.ack %@"))
      try await assertNoMutations(harness)
      app.terminate()
    }
  }

  // MARK: Applied

  /// Acknowledge: the mock records one ack, and the delivered notification is replaced in place.
  @MainActor
  func testAcknowledgeAppliesInPlace() async throws {
    let (harness, _) = try await launch(action: "PULSE_ACK", writes: .available, debugWrites: ["available"])
    let applied = try WriteCopy.english("notification.notice.appliedAcknowledged")
    try await expectNotice(body: applied, title: Self.alertTitle)

    let record = try await assertMutations(harness, operation: .acknowledge, count: 1)
    let object = try Self.json(record)
    XCTAssertEqual(object["fingerprint"] as? String, NotificationsUI.firingCriticalFingerprint)
    assertReplacedInPlace(applied: applied)
  }

  /// Silence 1 h with a valid reason: one silence whose matchers are the payload's scope, then "Silenced until …".
  @MainActor
  func testSilenceOneHourApplies() async throws {
    let (harness, _) = try await launch(action: "PULSE_SILENCE_1H", text: Self.reason, writes: .available,
                                        debugWrites: ["available"])
    let applied = try WriteCopy.english("notification.notice.appliedSilenced %@", "")
    try await expectNotice(body: applied, title: Self.alertTitle)

    let record = try await assertMutations(harness, operation: .createSilence, count: 1)
    let object = try Self.json(record)
    let matchers = (object["matchers"] as? [[String: Any]] ?? []).map { [$0["name"] as? String, $0["value"] as? String] }
    let scope = try Self.fixtureScope().map { [$0["name"], $0["value"]] }
    XCTAssertEqual(matchers, scope, "the silence's matchers are not the payload's scope")
    assertReplacedInPlace(applied: applied)
  }

  // MARK: No write

  /// A 5-character reason breaks the rationale rule: a failure notice with the rule's text, and no silence.
  @MainActor
  func testShortRationalePostsRuleNoticeAndNoWrite() async throws {
    let (harness, _) = try await launch(action: "PULSE_SILENCE_1H", text: "short", writes: .available,
                                        debugWrites: ["available"])
    try await expectNotice(body: try WriteCopy.english("detail.validation.rationaleTooShort"),
                           title: try Self.title("notification.notice.title.silence1h %@"))
    try await assertNoMutations(harness)
  }

  /// The server does not recognise this iPhone: a failure notice naming the reason, and no write.
  @MainActor
  func testDeniedPostsNotice() async throws {
    let (harness, _) = try await launch(action: "PULSE_ACK", writes: .available,
                                        debugWrites: ["denied:device-unrecognised"])
    let body = try WriteCopy.english("detail.denial.deviceUnrecognised %@", Self.nickname(harness))
    try await expectNotice(body: body, title: try Self.title("notification.notice.title.ack %@"))
    try await assertNoMutations(harness)
  }

  /// The server goes away while the ack is in flight: a "Couldn't reach …" notice.
  @MainActor
  func testUnreachablePostsFailureNotice() async throws {
    // The mock holds the ack for 4 s, inside the 4.5 s write deadline; the connection is cut as soon as the ack
    // lands, so the outcome is "unreachable", not "timed out". The prompt is answered without a fixed wait.
    let (harness, _) = try await launch(action: "PULSE_ACK", writes: .available,
                                        debugWrites: ["available", "latency:4000"], answerPrompt: false)
    var sent = false
    let deadline = ContinuousClock.now + .seconds(30)
    while !sent, ContinuousClock.now < deadline {
      sent = try await harness.primary.recordedRequests().contains { $0.operation == .acknowledge }
      if !sent {
        NotificationsUI.allowIfPrompted(timeout: 0)
        try await Task.sleep(for: .milliseconds(100))
      }
    }
    XCTAssertTrue(sent, "the ack was never sent")
    try await harness.primary.apply(.unreachable)

    let body = try WriteCopy.english("detail.outcome.unreachable %@", Self.nickname(harness))
    try await expectNotice(body: body, title: try Self.title("notification.notice.title.ack %@"))
  }

  // MARK: Helpers

  /// A push-capable mock with control routes, paired as the push server; the app launches with `action` injected on
  /// the `firing-critical` fixture.
  @MainActor
  private func launch(action: String, text: String? = nil, writes: MockWriteMode, debugWrites: [String],
                      answerPrompt: Bool = true) async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(
      self, configuration: .init(controlRoutes: true, pushCapability: true, writes: writes))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = debugWrites
      config.injectAction = (fixture: Self.fixture, action: action, text: text)
    }
    // The injector posts with the real system authorization.
    if answerPrompt { NotificationsUI.allowIfPrompted(timeout: 5) }
    return (harness, app)
  }

  /// Waits for a Pulse notification whose label contains `title` and `body`: as a banner, or in Notification Center
  /// (a passive re-post never shows a banner).
  @MainActor
  private func expectNotice(body: String, title: String, timeout: TimeInterval = 30,
                            file: StaticString = #filePath, line: UInt = #line) async throws {
    let springboard = NotificationsUI.springboard
    let match = NSPredicate(format: "(identifier == %@ OR identifier == %@) AND label CONTAINS %@ AND label CONTAINS %@",
                            "NotificationShortLookView", "ListCell", title, body)
    let element = springboard.descendants(matching: .any).matching(match).firstMatch
    let deadline = Date.now.addingTimeInterval(timeout)
    while Date.now < deadline {
      if element.waitForExistence(timeout: 2) { NotificationsUI.closeNotificationCenter(); return }
      NotificationsUI.openNotificationCenter()
      NotificationsUI.reveal(element)
      if element.waitForExistence(timeout: 2) { NotificationsUI.closeNotificationCenter(); return }
      NotificationsUI.closeNotificationCenter()
    }
    NotificationsUI.openNotificationCenter()
    let listed = NotificationsUI.pulseCells.allElementsBoundByIndex.map(\.label)
    NotificationsUI.closeNotificationCenter()
    XCTFail("no notification '\(title)' / '\(body)'; Notification Center lists \(listed)", file: file, line: line)
  }

  /// The re-post replaced the delivered notification: one cell for the alert, carrying `applied`, and none left with
  /// the fixture's firing body.
  @MainActor
  private func assertReplacedInPlace(applied: String, file: StaticString = #filePath, line: UInt = #line) {
    NotificationsUI.openNotificationCenter()
    let cells = NotificationsUI.notificationCells(titled: Self.alertTitle)
    let replaced = cells.matching(NSPredicate(format: "label CONTAINS %@", applied)).firstMatch
    XCTAssertTrue(replaced.waitForExistence(timeout: 5), "no replaced notification", file: file, line: line)
    let firing = cells.matching(NSPredicate(format: "label CONTAINS %@", Self.firingBody)).firstMatch
    XCTAssertFalse(firing.exists, "the firing notification is still listed beside the replacement",
                   file: file, line: line)
    XCTAssertEqual(cells.count, 1, "the alert has \(cells.count) notifications, not one replaced in place",
                   file: file, line: line)
    NotificationsUI.closeNotificationCenter()
  }

  /// The push server recorded `count` `operation` requests, each answered 2xx, and no other mutation. Returns the
  /// first.
  @MainActor
  @discardableResult
  private func assertMutations(_ harness: MockHarness, operation: ContractOperation, count: Int,
                               file: StaticString = #filePath, line: UInt = #line) async throws -> MockRequestRecord {
    let mutations = try await harness.primary.recordedRequests().filter { $0.operation?.isMutation == true }
    XCTAssertEqual(mutations.map(\.operation), Array(repeating: operation, count: count),
                   "recorded mutations", file: file, line: line)
    for record in mutations {
      XCTAssertTrue((200..<300).contains(record.status), "\(operation.rawValue) status \(record.status)",
                    file: file, line: line)
    }
    return try XCTUnwrap(mutations.first, "no \(operation.rawValue) request", file: file, line: line)
  }

  /// The push server recorded zero mutation requests.
  @MainActor
  private func assertNoMutations(_ harness: MockHarness, file: StaticString = #filePath, line: UInt = #line)
    async throws {
    // A write sent alongside the notice would land within the write deadline.
    try await Task.sleep(for: .seconds(2))
    let mutations = try await harness.primary.recordedRequests().filter { $0.operation?.isMutation == true }
    XCTAssertTrue(mutations.isEmpty, "mutations were sent: \(mutations.map(\.target))", file: file, line: line)
  }

  /// The failure notice title for `key` (an action's title with the alert name filled in).
  private static func title(_ key: String) throws -> String {
    try WriteCopy.english(key, alertTitle)
  }

  /// The saved nickname of the push server: the mock's host, as the app names an unnamed server.
  @MainActor
  private static func nickname(_ harness: MockHarness) -> String {
    harness.primary.baseURL.host() ?? harness.primary.baseURL.absoluteString
  }

  private static func json(_ record: MockRequestRecord) throws -> [String: Any] {
    let body = try XCTUnwrap(record.redactedBody, "the request has no body")
    return try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any], "the body is not an object")
  }

  /// `pulse.alert.scope` of the fixture, as name/value pairs.
  private static func fixtureScope() throws -> [[String: String]] {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: "push-payload", kind: .payload, scenario: fixture)
    let object = try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any]
    let pulse = object?["pulse"] as? [String: Any]
    let alert = pulse?["alert"] as? [String: Any]
    return try XCTUnwrap(alert?["scope"] as? [[String: String]], "\(fixture) has no pulse.alert.scope")
  }
}
