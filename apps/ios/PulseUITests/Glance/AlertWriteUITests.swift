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
    // Nothing typed yet: Submit is disabled, but the reason is not reported as wrong.
    let submit = MonitoringUI.expect(app, "glance.silenceForm.submit")
    MonitoringUI.expectMatch(submit, NSPredicate(format: "isEnabled == false"))
    let message = "glance.silenceForm.validation.rationaleTooShort"
    MonitoringUI.reveal(app, "glance.silenceForm.rationaleCount")
    XCTAssertFalse(app.element(message).exists, "the reason message shows before anything was typed")
    try typeRationale("short", in: app)

    MonitoringUI.expectMatch(submit, NSPredicate(format: "isEnabled == false"))
    MonitoringUI.reveal(app, message)
    let silences = try await harness.primary.recordedRequests().filter { $0.operation == .createSilence }
    XCTAssertTrue(silences.isEmpty, "a silence was sent with a short reason")
  }

  /// The menu opens from both ends and the middle of its row, not only from its label.
  @MainActor
  func testAddMatcherOpensFromAnywhereInItsRow() async throws {
    let (_, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.silence").tap()
    let add = MonitoringUI.expect(app, "glance.silenceForm.addMatcher")
    MonitoringScreens.awaitStableFrame(add)
    let row = app.cells.containing(.any, identifier: "glance.silenceForm.addMatcher").firstMatch
    XCTAssertTrue(row.exists, "Add matcher is in no row")
    let severity = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'severity'")).firstMatch
    for point in [CGVector(dx: 0.02, dy: 0.15), CGVector(dx: 0.5, dy: 0.5), CGVector(dx: 0.98, dy: 0.85)] {
      row.coordinate(withNormalizedOffset: point).tap()
      XCTAssertTrue(severity.waitForExistence(timeout: 5), "a tap at \(point) of the row does not open the menu")
      severity.tap()
      // Removed again, so that the menu offers it at the next point.
      MonitoringUI.expect(app, "glance.silenceForm.chip.severity.remove").tap()
      XCTAssertTrue(app.element("glance.silenceForm.chip.severity").waitForNonExistence(timeout: 5),
                    "the severity matcher was not removed")
      MonitoringScreens.awaitStableFrame(add)
    }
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

  // MARK: Text size changes

  /// Changing the text size unloads detail's lazy rows, including the one with the Expire button. The sheet stays
  /// open with the typed reason, and still expires the silence it was opened for. At AX5, where the change moves that row
  /// far enough: at the default size it stays loaded.
  @MainActor
  func testExpireSheetSurvivesTextSizeChange() async throws {
    let typed = "Maintenance finished early"
    let (harness, app) = try await launchPushServer(contentSize: .ax5)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.serviceCheck)
    MonitoringUI.reveal(app, "glance.write.expire.0").tap()
    let reason = MonitoringUI.expect(app, "glance.expire.reason")
    reason.tap()
    reason.typeText(typed)

    try changeTextSize(app)
    XCTAssertTrue(app.element("glance.expire.confirm").exists, "the expire sheet closed when the text size changed")
    XCTAssertEqual(reason.value as? String, typed, "the typed reason was lost")

    MonitoringUI.reveal(app, "glance.expire.confirm").tap()
    let record = try await serveAfterWrite(.expireSilence, harness, Self.alerts { body in
      Self.unsilence(&body, Self.serviceCheck)
    })
    let object = try XCTUnwrap(try record.redactedBody.flatMap { try JSONSerialization.jsonObject(with: $0) }
                                 as? [String: Any], "the expire request has no JSON body")
    XCTAssertEqual(object["silenceId"] as? String, "00000000-0000-4000-8000-000000000001")
    XCTAssertTrue(app.element("glance.expire.confirm").waitForNonExistence(timeout: 15),
                  "the expire sheet did not close after the write applied")
    try await assertOneRequest(.expireSilence, harness)
  }

  /// As above for the remove-acknowledgement confirmation, which still removes the acknowledgement afterwards.
  @MainActor
  func testRemoveAckConfirmationSurvivesTextSizeChange() async throws {
    let acknowledged = try Self.alerts { Self.acknowledge(&$0, Self.hostDown, note: nil) }
    let (harness, app) = try await launchPushServer { harness in
      try await harness.overrideBody(acknowledged, for: .alerts)
    }
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.removeAck").tap()
    let confirm = app.buttons.matching(identifier: "glance.write.removeAck.confirm").firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no remove-acknowledgement confirmation")

    try changeTextSize(app)
    XCTAssertTrue(confirm.exists, "the confirmation closed when the text size changed")

    confirm.tap()
    try await serveAfterWrite(.removeAcknowledgement, harness, Self.alerts { _ in })
    let status = MonitoringUI.reveal(app, "glance.write.removeAck.status")
    MonitoringUI.expectMatch(status, Self.labelContains("Not acknowledged"), timeout: 15)
    try await assertOneRequest(.removeAcknowledgement, harness)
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

  // MARK: Denied

  /// Each server denial, plus the client-observed `credential-not-received`: the hint hides the controls and the
  /// unavailable line shows the denial's copy.
  @MainActor
  func testDeniedHidesControls() async throws {
    executionTimeAllowance = 900
    let cases: [(argument: String, key: String)] = [
      ("device-unrecognised", "detail.denial.deviceUnrecognised %@"),
      ("auth-mode-none", "detail.denial.authModeNone %@"),
      ("no-trusted-identity", "detail.denial.noTrustedIdentity %@"),
      ("push-inactive", "detail.denial.pushInactive %@"),
      ("write-path-degraded", "detail.denial.writesUnavailable %@"),
      ("capability-false", "detail.denial.writesUnavailable %@"),
      ("credential-not-received", "detail.denial.credentialNotReceived %@"),
    ]
    for (argument, key) in cases {
      do {
        let (harness, app) = try await launchPushServer(writes: .available, debugWrites: ["denied:\(argument)"])
        let copy = try WriteCopy.english(key, Self.nickname(harness))
        try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
        let unavailable = MonitoringUI.expect(app, "glance.write.unavailable", timeout: 20)
        MonitoringUI.expectMatch(unavailable, Self.labelContains(copy), timeout: 15)
        XCTAssertFalse(app.element("glance.write.ack").exists, "Acknowledge is offered while denied:\(argument)")
        XCTAssertFalse(app.element("glance.write.silence").exists, "Silence is offered while denied:\(argument)")
        let writes = try await harness.primary.recordedRequests().filter { $0.operation?.isMutation == true }
        XCTAssertTrue(writes.isEmpty, "a write was sent while denied:\(argument)")
        app.terminate()
      }
    }
  }

  // MARK: Server refusals

  /// One refusal scenario from the contract fixtures per mutation route: the kind's status line shows its failure
  /// copy, with Retry.
  @MainActor
  func testServerRefusalPerRoute() async throws {
    executionTimeAllowance = 900

    do { // acknowledge
      let (harness, app) = try await launchPushServer()
      try await harness.select(scenario: "failed-alert-not-firing", for: .acknowledge, on: harness.primary)
      try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
      MonitoringUI.reveal(app, "glance.write.ack").tap()
      try expectFailure(app, kind: "ack", copy: try WriteCopy.english("detail.outcome.alertNotFiring"))
      try await assertRequests(.acknowledge, harness, count: 1)
      app.terminate()
    }

    do { // remove acknowledgement
      let acknowledged = try Self.alerts { Self.acknowledge(&$0, Self.hostDown, note: nil) }
      let (harness, app) = try await launchPushServer { harness in
        try await harness.overrideBody(acknowledged, for: .alerts)
      }
      try await harness.select(scenario: "failed-write-failed", for: .removeAcknowledgement, on: harness.primary)
      try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
      MonitoringUI.reveal(app, "glance.write.removeAck").tap()
      let confirm = app.buttons.matching(identifier: "glance.write.removeAck.confirm").firstMatch
      XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no remove-acknowledgement confirmation")
      confirm.tap()
      try expectFailure(app, kind: "removeAck", copy: try WriteCopy.english("detail.outcome.serverError"))
      try await assertRequests(.removeAcknowledgement, harness, count: 1)
      app.terminate()
    }

    do { // create silence
      let (harness, app) = try await launchPushServer()
      try await harness.select(scenario: "failed-upstream-timeout", for: .createSilence, on: harness.primary)
      try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
      MonitoringUI.reveal(app, "glance.write.silence").tap()
      MonitoringUI.expect(app, "glance.silenceForm.root")
      try selectPreset4h(app)
      try typeRationale("Planned maintenance on the host", in: app)
      MonitoringUI.expect(app, "glance.silenceForm.submit").tap()
      // The form stays open with the failure line and Retry; closing it leaves the line under Silence.
      let copy = try WriteCopy.english("detail.outcome.upstreamTimeout")
      MonitoringUI.expect(app, "glance.write.silence.retry", timeout: 15)
      XCTAssertTrue(Self.text(copy, in: app).waitForExistence(timeout: 5), "the form does not show '\(copy)'")
      MonitoringUI.expect(app, "glance.silenceForm.cancel").tap()
      XCTAssertTrue(app.element("glance.silenceForm.root").waitForNonExistence(timeout: 10))
      try expectFailure(app, kind: "silence", copy: copy)
      try await assertRequests(.createSilence, harness, count: 1)
      app.terminate()
    }

    do { // expire silence
      let (harness, app) = try await launchPushServer()
      try await harness.select(scenario: "failed-silence-gone", for: .expireSilence, on: harness.primary)
      try MonitoringUI.openAlertDetail(app, fingerprint: Self.serviceCheck)
      MonitoringUI.reveal(app, "glance.write.expire.0").tap()
      MonitoringUI.expect(app, "glance.expire.confirm").tap()
      let copy = try WriteCopy.english("detail.outcome.silenceGone")
      MonitoringUI.expect(app, "glance.write.expireSilence.retry", timeout: 15)
      XCTAssertTrue(Self.text(copy, in: app).waitForExistence(timeout: 5), "the sheet does not show '\(copy)'")
      MonitoringUI.expect(app, "glance.expire.cancel").tap()
      XCTAssertTrue(app.element("glance.expire.confirm").waitForNonExistence(timeout: 10))
      try expectFailure(app, kind: "expireSilence", copy: copy)
      try await assertRequests(.expireSilence, harness, count: 1)
      app.terminate()
    }
  }

  /// A `device-unauthorized` refusal turns writes off through the hint; the failure line stays.
  @MainActor
  func testRefusalStaysVisibleAfterHintChange() async throws {
    let (harness, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    let ack = MonitoringUI.reveal(app, "glance.write.ack")
    // From now on the server refuses this iPhone on writes, and its session reports it unrecognised, so a
    // re-handshake after the refusal keeps writes off. Set after the detail route, whose relaunch re-applies
    // `-PulseDebugWrites available` on the mock.
    try await harness.primary.setWrites(.denied(.refused(.deviceUnauthorized)))
    ack.tap()

    let copy = try WriteCopy.english("detail.outcome.deviceUnauthorized %@", Self.nickname(harness))
    let status = MonitoringUI.expect(app, "glance.write.ack.status", timeout: 15)
    MonitoringUI.expectMatch(status, Self.labelContains(copy))
    MonitoringUI.expect(app, "glance.write.unavailable", timeout: 15)
    XCTAssertTrue(app.element("glance.write.ack").waitForNonExistence(timeout: 10),
                  "Acknowledge is still offered after the refusal")
    XCTAssertFalse(app.element("glance.write.silence").exists, "Silence is still offered after the refusal")
    // Still there once any re-handshake has settled.
    try await Task.sleep(for: .seconds(3))
    MonitoringUI.expectMatch(app.element("glance.write.ack.status"), Self.labelContains(copy))
    XCTAssertFalse(app.element("glance.write.ack").exists, "Acknowledge came back after the refusal")
    try await assertRequests(.acknowledge, harness, count: 1)
  }

  // MARK: Unreachable and timeout

  /// The connection drops while the ack is held: "Couldn't reach …" with Retry. Once the server is back, Retry
  /// resends the same body under the same `Idempotency-Key`.
  @MainActor
  func testUnreachableShowsRetry() async throws {
    executionTimeAllowance = 300
    let (harness, app) = try await launchPushServer()
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    MonitoringUI.reveal(app, "glance.write.ack").tap()

    let firstRecord = try await harness.waitForRequest(.acknowledge, timeout: 10)
    let first = try XCTUnwrap(firstRecord, "no first ack request")
    let firstKey = try XCTUnwrap(first.headers["idempotency-key"], "the first ack has no Idempotency-Key")
    try await harness.primary.apply(.unreachable)

    let copy = try WriteCopy.english("detail.outcome.unreachable %@", Self.nickname(harness))
    let status = MonitoringUI.expect(app, "glance.write.ack.status", timeout: 15)
    MonitoringUI.expectMatch(status, Self.labelContains(copy))
    MonitoringUI.expect(app, "glance.write.ack.retry")

    try await harness.primary.apply(.normal)
    harness.clearRecordedRequests()
    // Retry once the server is back and writes are offered again.
    try await expectAttribute(app.element(Identifiers.chromeServer),
                               Self.labelContains(StateText.live), timeout: 30,
                               description: "contain '\(StateText.live)'")
    MonitoringUI.expect(app, "glance.write.ack", timeout: 30)
    MonitoringUI.reveal(app, "glance.write.ack.retry").tap()

    let retried = try await serveAfterWrite(.acknowledge, harness,
                                            Self.alerts { Self.acknowledge(&$0, Self.hostDown, note: nil) })
    XCTAssertEqual(retried.headers["idempotency-key"], firstKey, "Retry sent a different Idempotency-Key")
    MonitoringUI.expectMatch(app.element("glance.write.ack.status"),
                             Self.labelContains("Acknowledged by Example Operator"), timeout: 15)
    try await assertRequests(.acknowledge, harness, count: 1)
  }

  /// No answer within the write deadline: the timed-out line with Retry, inside 5 s of the tap.
  @MainActor
  func testTimeoutShowsMayHaveApplied() async throws {
    let (harness, app) = try await launchPushServer(debugWrites: ["available", "latency:6000"], latency: nil)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    let ack = MonitoringUI.reveal(app, "glance.write.ack")
    let copy = try WriteCopy.english("detail.outcome.timedOut")
    ack.tap()

    // Measured from the moment the held request reached the mock (the tap's send), not from the runner's tap, whose
    // idle wait would add XCUITest overhead. The label is polled every 100 ms.
    let sentRecord = try await harness.waitForRequest(.acknowledge, timeout: 5)
    let sent = try XCTUnwrap(sentRecord, "no ack request").receivedAt
    let status = app.element("glance.write.ack.status")
    var shownAt: ContinuousClock.Instant?
    while ContinuousClock.now - sent < .seconds(15) {
      if status.exists, status.label.contains(copy) { shownAt = .now; break }
      try await Task.sleep(for: .milliseconds(100))
    }
    let shown = try XCTUnwrap(shownAt, "the timed-out line never appeared; status is '\(status.label)'")
    XCTAssertLessThanOrEqual(shown - sent, .seconds(5), "the timed-out line took \(shown - sent)")
    MonitoringUI.expect(app, "glance.write.ack.retry")
    // The mock records the 200 it sends once the hold ends; the app gave up first.
    try await assertRequests(.acknowledge, harness, count: 1)
  }

  // MARK: Helpers

  /// Has the running app lay itself out at other text sizes and back. The clipping audit does that; what it finds is
  /// `GlanceAccessibilityTests`' business, not this one's.
  @MainActor
  private func changeTextSize(_ app: XCUIApplication) throws {
    try app.performAccessibilityAudit(for: .textClipped) { _ in true }
    // A presentation that lost its row needs a moment to slide away.
    Thread.sleep(forTimeInterval: 2)
  }

  /// Mocks with push and control routes; the first is paired as the push server, `-PulseDebugWrites` gets
  /// `debugWrites`, and every mutation reply is held for `latency` (none when nil). `prepare` runs before launch.
  @MainActor
  private func launchPushServer(count: Int = 1, writes: MockWriteMode = .unsupported,
                                debugWrites: [String] = ["available"], latency: Duration? = writeLatency,
                                contentSize: LaunchConfiguration.ContentSize = .standard,
                                prepare: ((MockHarness) async throws -> Void)? = nil)
    async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(
      self, count: count, configuration: .init(controlRoutes: true, pushCapability: true, writes: writes))
    NotificationsScreens.clearPushState(after: self, using: harness)
    if let prepare { try await prepare(harness) }
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = debugWrites
      config.contentSize = contentSize
    }
    if let latency {
      for mock in harness.mocks { try await mock.setWriteLatency(latency) }
    }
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

  /// The kind's status line shows `copy`, with Retry.
  @MainActor
  private func expectFailure(_ app: XCUIApplication, kind: String, copy: String,
                             file: StaticString = #filePath, line: UInt = #line) throws {
    let status = MonitoringUI.reveal(app, "glance.write.\(kind).status", file: file, line: line)
    MonitoringUI.expectMatch(status, Self.labelContains(copy), timeout: 15, file: file, line: line)
    MonitoringUI.reveal(app, "glance.write.\(kind).retry", file: file, line: line)
  }

  /// The push server recorded `count` `operation` requests (each answered 2xx when `applied`).
  @MainActor
  private func assertRequests(_ operation: ContractOperation, _ harness: MockHarness, count: Int,
                              applied: Bool? = nil, file: StaticString = #filePath, line: UInt = #line)
    async throws {
    let records = try await harness.primary.recordedRequests().filter { $0.operation == operation }
    XCTAssertEqual(records.count, count, "\(operation.rawValue) requests", file: file, line: line)
    if let applied {
      for record in records {
        XCTAssertEqual((200..<300).contains(record.status), applied, "\(operation.rawValue) status \(record.status)",
                       file: file, line: line)
      }
    }
  }

  /// The saved nickname of the push server: the mock's host, as the app names an unnamed server.
  @MainActor
  private static func nickname(_ harness: MockHarness) -> String {
    harness.primary.baseURL.host() ?? harness.primary.baseURL.absoluteString
  }

  /// Any element whose label contains `text`.
  @MainActor
  private static func text(_ text: String, in app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(labelContains(text)).firstMatch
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

/// English values from the Glance string catalog, read from the source tree so failure assertions use the exact
/// copy the app shows instead of retyped variants.
enum WriteCopy {
  nonisolated(unsafe) private static var cache: [String: Any]?

  /// The English value of `key` with each `%@` filled from `arguments`, in order.
  static func english(_ key: String, _ arguments: String...) throws -> String {
    let strings = try catalog()
    let entry = try XCTUnwrap(strings[key] as? [String: Any], "the Glance catalog has no key '\(key)'")
    let localizations = try XCTUnwrap(entry["localizations"] as? [String: Any])
    let english = try XCTUnwrap(localizations["en"] as? [String: Any])
    let unit = try XCTUnwrap(english["stringUnit"] as? [String: Any])
    var value = try XCTUnwrap(unit["value"] as? String, "'\(key)' has no English value")
    for argument in arguments {
      guard let range = value.range(of: "%@") else { break }
      value.replaceSubrange(range, with: argument)
    }
    return value
  }

  private static func catalog() throws -> [String: Any] {
    if let cache { return cache }
    let repo = try FixtureCatalog.locate().resolvedRoot.deletingLastPathComponent()
    let url = repo.appending(path: "apps/ios/Packages/PulseApp/Sources/Glance/Resources/Localizable.xcstrings")
    let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
    let strings = try XCTUnwrap(object?["strings"] as? [String: Any], "the Glance catalog has no strings")
    cache = strings
    return strings
  }
}
