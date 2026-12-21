import XCTest
import PulseKit
import PulseMock

/// Writes from alert detail that succeed: acknowledge (with and without a note), remove acknowledgement, silence
/// through the form, expire a silence, plus the not-push-server footnote.
///
/// The mock serves static alert fixtures, so each test models the server's change itself: the mock holds every
/// mutation reply for `writeLatency`, and while it is held the test overrides `GET /api/alerts` with the post-write
/// state. The status line is then read from the coordinator's re-read, never from optimistic text, and each test
/// asserts the mock recorded exactly one request for its operation.
final class AlertWriteUITests: XCTestCase {
  private static let hostDown = "0000000000000001"
  /// Silenced in the typical alerts fixture by silence `…0001` (its only listed silence, row 0).
  private static let serviceCheck = "0000000000000003"
  private static let newSilenceID = "00000000-0000-4000-8000-0000000000a1"
  private static let writeLatency: Duration = .seconds(2)

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 180
  }

  // MARK: Acknowledge

  @MainActor
  func testAcknowledge() async throws {
    let (harness, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.ack").tap()

    try await serveAfterWrite(.acknowledge, harness, Self.alerts { Self.acknowledge(&$0, Self.hostDown, note: nil) })
    let status = MonitoringUI.expect(app, "glance.write.ack.status", timeout: 15)
    MonitoringUI.expectMatch(status, Self.labelContains("Acknowledged by Example Operator"))
    MonitoringUI.expect(app, "glance.write.removeAck", timeout: 15)
    try await assertOneRequest(.acknowledge, harness)
  }

  @MainActor
  func testAcknowledgeWithNote() async throws {
    let note = "Investigating the feed"
    let (harness, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.ack.noteToggle").tap()
    let field = MonitoringUI.expect(app, "glance.write.ack.note")
    field.tap()
    field.typeText(note)
    MonitoringUI.expectMatch(app.element("glance.write.ack.noteCount"),
                             Self.labelContains("\(note.count) of \(MutationLimits.noteMaxChars) characters"))
    MonitoringUI.reveal(app, "glance.write.ack").tap()

    let record = try await serveAfterWrite(.acknowledge, harness,
                                           Self.alerts { Self.acknowledge(&$0, Self.hostDown, note: note) })
    let body = try XCTUnwrap(record.redactedBody, "the ack request has no body")
    let object = try XCTUnwrap(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    XCTAssertEqual(object["note"] as? String, note, "the recorded ack does not carry the note")
    XCTAssertEqual(object["fingerprint"] as? String, Self.hostDown)

    let status = MonitoringUI.expect(app, "glance.write.ack.status", timeout: 15)
    MonitoringUI.expectMatch(status, Self.labelContains("Acknowledged by Example Operator"))
    try await assertOneRequest(.acknowledge, harness)
  }

  @MainActor
  func testRemoveAcknowledgement() async throws {
    let acknowledged = try Self.alerts { Self.acknowledge(&$0, Self.hostDown, note: nil) }
    let (harness, app) = try await launchPushServer { harness in
      try await harness.overrideBody(acknowledged, for: .alerts)
    }
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.removeAck").tap()
    // The confirmation dialog can expose its button more than once.
    let confirm = app.buttons.matching(identifier: "glance.write.removeAck.confirm").firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no remove-acknowledgement confirmation")
    confirm.tap()

    try await serveAfterWrite(.removeAcknowledgement, harness, Self.alerts { _ in })
    let status = MonitoringUI.expect(app, "glance.write.removeAck.status", timeout: 15)
    MonitoringUI.expectMatch(status, Self.labelContains("Not acknowledged"))
    try await assertOneRequest(.removeAcknowledgement, harness)
  }

  // MARK: Silence

  @MainActor
  func testSilenceViaForm() async throws {
    let (harness, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.silence").tap()
    MonitoringUI.expect(app, "glance.silenceForm.root")

    XCTAssertTrue(app.element("glance.silenceForm.chip.alertname").waitForExistence(timeout: 5),
                  "the form has no alertname chip")
    XCTAssertFalse(app.element("glance.silenceForm.chip.alertname.remove").exists,
                   "the alertname chip can be removed")
    try selectPreset4h(app)
    try typeRationale("Planned maintenance on the host", in: app)
    let submit = MonitoringUI.expect(app, "glance.silenceForm.submit")
    MonitoringUI.expectMatch(submit, NSPredicate(format: "isEnabled == true"))
    submit.tap()

    let record = try await serveAfterWrite(.createSilence, harness, Self.alerts { body in
      Self.silence(&body, Self.hostDown, silenceID: Self.newSilenceID)
    })
    let object = try XCTUnwrap(try record.redactedBody.flatMap { try JSONSerialization.jsonObject(with: $0) }
                                 as? [String: Any], "the silence request has no JSON body")
    let matchers = object["matchers"] as? [[String: Any]] ?? []
    XCTAssertTrue(matchers.contains { $0["name"] as? String == "alertname" && $0["value"] as? String == "HostDown" },
                  "the recorded silence has no alertname matcher")

    XCTAssertTrue(app.element("glance.silenceForm.root").waitForNonExistence(timeout: 15),
                  "the silence form did not close after the write applied")
    let status = MonitoringUI.reveal(app, "glance.write.silence.status")
    MonitoringUI.expectMatch(status, Self.labelContains("Silenced until"))
    try await assertOneRequest(.createSilence, harness)
  }

  @MainActor
  func testSilenceSubmitDisabledForShortReason() async throws {
    let (harness, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.silence").tap()
    MonitoringUI.expect(app, "glance.silenceForm.root")
    try typeRationale("short", in: app)

    let submit = MonitoringUI.expect(app, "glance.silenceForm.submit")
    MonitoringUI.expectMatch(submit, NSPredicate(format: "isEnabled == false"))
    MonitoringUI.reveal(app, "glance.silenceForm.validation.rationaleTooShort")
    let silences = try await harness.primary.recordedRequests().filter { $0.operation == .createSilence }
    XCTAssertTrue(silences.isEmpty, "a silence was sent with a short reason")
  }

  // MARK: Expire

  @MainActor
  func testExpireWithReason() async throws {
    let (harness, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.serviceCheck)
    MonitoringUI.reveal(app, "glance.write.expire.0").tap()
    let reason = MonitoringUI.expect(app, "glance.expire.reason")
    reason.tap()
    reason.typeText("Maintenance finished early")
    let confirm = MonitoringUI.expect(app, "glance.expire.confirm")
    confirm.tap()

    let record = try await serveAfterWrite(.expireSilence, harness, Self.alerts { body in
      Self.unsilence(&body, Self.serviceCheck)
    })
    let object = try XCTUnwrap(try record.redactedBody.flatMap { try JSONSerialization.jsonObject(with: $0) }
                                 as? [String: Any], "the expire request has no JSON body")
    XCTAssertEqual(object["silenceId"] as? String, "00000000-0000-4000-8000-000000000001")

    XCTAssertTrue(app.element("glance.expire.confirm").waitForNonExistence(timeout: 15),
                  "the expire sheet did not close after the write applied")
    let status = MonitoringUI.reveal(app, "glance.write.expireSilence.status")
    MonitoringUI.expectMatch(status, NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@",
                                                 "Silence expired", "Not silenced"))
    try await assertOneRequest(.expireSilence, harness)
  }

  // MARK: Not the push server

  @MainActor
  func testNonPushServerShowsFootnote() async throws {
    // Two mocks: the seeded pairing is with the first, and the last one launched is active.
    let (harness, app) = try await launchPushServer(count: 2)
    // Delivered to the running app, so the route reaches the current (active, non-push) server.
    try MonitoringUI.deliver(app, "alert?fp=\(Self.hostDown)")
    MonitoringUI.expect(app, Identifiers.alertDetailRoot, timeout: 15)
    MonitoringUI.reveal(app, "alertDetail.accessory.footnote")
    XCTAssertFalse(app.element("glance.write.ack").exists, "Acknowledge is offered on a server that is not the push server")
    XCTAssertFalse(app.element("glance.write.silence").exists, "Silence is offered on a server that is not the push server")
    let writes = try await harness.mocks[1].recordedRequests().filter { $0.operation?.isMutation == true }
    XCTAssertTrue(writes.isEmpty)
  }

  // MARK: Helpers

  /// Mocks with push and control routes; the first is paired as the push server, `-PulseDebugWrites available`, and
  /// every mutation reply is held for `writeLatency`. `prepare` runs before launch.
  @MainActor
  private func launchPushServer(count: Int = 1, prepare: ((MockHarness) async throws -> Void)? = nil)
    async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(self, count: count,
                                              configuration: .init(controlRoutes: true, pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    if let prepare { try await prepare(harness) }
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = ["available"]
    }
    for mock in harness.mocks { try await mock.setWriteLatency(Self.writeLatency) }
    return (harness, app)
  }

  /// Waits for the push server to record `operation` (its reply is still held), then serves `alerts` as the server's
  /// post-write state for the re-read. Returns the recorded request.
  @MainActor
  @discardableResult
  private func serveAfterWrite(_ operation: ContractOperation, _ harness: MockHarness, _ alerts: Data,
                               file: StaticString = #filePath, line: UInt = #line) async throws -> MockRequestRecord {
    let record = try await harness.waitForRequest(operation, timeout: 10)
    let found = try XCTUnwrap(record, "the mock recorded no \(operation.rawValue)", file: file, line: line)
    try await harness.overrideBody(alerts, for: .alerts, on: harness.primary)
    return found
  }

  /// The push server recorded exactly one `operation` request, answered 2xx.
  @MainActor
  private func assertOneRequest(_ operation: ContractOperation, _ harness: MockHarness,
                                file: StaticString = #filePath, line: UInt = #line) async throws {
    let records = try await harness.primary.recordedRequests().filter { $0.operation == operation }
    XCTAssertEqual(records.count, 1, "\(operation.rawValue) requests", file: file, line: line)
    XCTAssertTrue((200..<300).contains(records.first?.status ?? 0), "\(operation.rawValue) was not applied",
                  file: file, line: line)
  }

  /// Picks the 4 h preset. A segmented picker may expose its segments by label only, so the identifier is tried
  /// first and the segment's catalog label second.
  @MainActor
  private func selectPreset4h(_ app: XCUIApplication) throws {
    let byID = app.element("glance.silenceForm.preset.4h")
    if byID.waitForExistence(timeout: 2), byID.isHittable {
      byID.tap()
    } else {
      let segment = app.segmentedControls.buttons["4 h"]
      XCTAssertTrue(segment.waitForExistence(timeout: 5), "the 4 h preset is not shown")
      segment.tap()
    }
    MonitoringUI.expect(app, "glance.silenceForm.endsAt")
  }

  @MainActor
  private func typeRationale(_ text: String, in app: XCUIApplication) throws {
    let field = MonitoringUI.reveal(app, "glance.silenceForm.rationale")
    field.tap()
    field.typeText(text)
  }

  // MARK: Fixture edits

  /// The typical alerts fixture after `edit`.
  private nonisolated static func alerts(_ edit: (inout [String: Any]) -> Void) throws -> Data {
    try MonitoringUI.edited(.alerts) { edit(&$0) }
  }

  private nonisolated static func acknowledge(_ body: inout [String: Any], _ fingerprint: String, note: String?) {
    MonitoringUI.editEach(&body, "alerts") { _, alert in
      guard alert["fingerprint"] as? String == fingerprint else { return }
      var ack: [String: Any] = ["at": "2026-01-01T00:01:00.000Z", "by": "Example Operator"]
      ack["note"] = note ?? NSNull()
      alert["ack"] = ack
    }
  }

  private nonisolated static func silence(_ body: inout [String: Any], _ fingerprint: String, silenceID: String) {
    MonitoringUI.editEach(&body, "alerts") { _, alert in
      guard alert["fingerprint"] as? String == fingerprint else { return }
      alert["silencedBy"] = [silenceID]
      alert["state"] = "silenced"
    }
    var silences = body["silences"] as? [[String: Any]] ?? []
    silences.append([
      "comment": "[pulse] Planned maintenance on the host", "createdBy": "Example Operator",
      "endsAt": "2026-01-01T04:00:00.000Z", "id": silenceID, "startsAt": "2026-01-01T00:00:00.000Z",
      "state": "active",
      "matchers": [["isEqual": true, "isRegex": false, "name": "alertname", "value": "HostDown"]],
    ])
    body["silences"] = silences
  }

  private nonisolated static func unsilence(_ body: inout [String: Any], _ fingerprint: String) {
    var expired: Set<String> = []
    MonitoringUI.editEach(&body, "alerts") { _, alert in
      guard alert["fingerprint"] as? String == fingerprint else { return }
      expired.formUnion(alert["silencedBy"] as? [String] ?? [])
      alert["silencedBy"] = [String]()
      alert["state"] = "firing"
    }
    let silences = body["silences"] as? [[String: Any]] ?? []
    body["silences"] = silences.filter { !expired.contains($0["id"] as? String ?? "") }
  }

  private static func labelContains(_ text: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", text) }
}
