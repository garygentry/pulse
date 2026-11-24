import XCTest
import PulseKit
import PulseMock

/// Alert detail against the mock: every section of a typical alert, the no-longer-active states (absent on open,
/// removed while open), long annotations at AX5, no target, missing silences, routing variants and acknowledgement.
final class AlertDetailUITests: XCTestCase {
  /// `typical` fingerprints: HostDown (critical, host target, routed by an override), ScrapeTargetUnknown (warning,
  /// no target), ServiceCheckFailing (warning, silenced).
  private static let hostDown = "0000000000000001"
  private static let noTarget = "0000000000000002"
  private static let silenced = "0000000000000003"

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// An alert link whose fingerprint is not firing: the banner and "Show firing alerts", which lands on Alerts.
  @MainActor
  func testAbsentFingerprint() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openAlertDetail(app, fingerprint: "0123456789abcdef")

    MonitoringUI.expect(app, Identifiers.alertDetailNoLongerActive)
    let open = app.buttons[Identifiers.alertDetailOpenAlerts]
    XCTAssertTrue(open.waitForExistence(timeout: 5), "\(Identifiers.alertDetailOpenAlerts) did not appear")
    XCTAssertFalse(app.element(Identifiers.alertDetailName).exists, "an absent alert shows identity content")
    open.tap()
    MonitoringUI.expect(app, Identifiers.alertsFiringList)
    XCTAssertTrue(app.element(Identifiers.alertDetailRoot).waitForNonExistence(timeout: 5),
                  "the detail stayed after opening the Alerts root")
  }

  /// An open detail whose alert stops firing stays open with the banner and the last-seen content.
  @MainActor
  func testRemovedWhileOpen() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    let name = MonitoringUI.expect(app, Identifiers.alertDetailName)
    XCTAssertTrue(name.label.contains("HostDown"), "name: \(name.label)")

    try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
      body["alerts"] = (body["alerts"] as? [[String: Any]] ?? []).filter { $0["fingerprint"] as? String != Self.hostDown }
    }, for: .alerts)
    _ = try await harness.primary.emitTick(changing: [.alerts])

    MonitoringUI.expect(app, Identifiers.alertDetailNoLongerActive, timeout: 15)
    XCTAssertTrue(app.element(Identifiers.alertDetailRoot).exists, "the detail closed")
    XCTAssertTrue(app.element(Identifiers.alertDetailName).label.contains("HostDown"), "the last-seen content is gone")
    XCTAssertFalse(app.buttons[Identifiers.alertDetailOpenAlerts].exists,
                   "a last-seen alert offers the jump meant for an unknown one")
  }

  /// A typical alert shows every section in order.
  @MainActor
  func testTypicalSections() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)

    XCTAssertTrue(MonitoringUI.expect(app, Identifiers.alertDetailName).label.contains("HostDown"))
    MonitoringUI.expect(app, Identifiers.alertDetailSeverity)
    MonitoringUI.expect(app, Identifiers.alertDetailState)
    let target = MonitoringUI.expect(app, Identifiers.alertDetailTarget)
    XCTAssertTrue((target.value as? String ?? "").contains("host-001.example.net"), "target: \(target.label)")
    MonitoringUI.expect(app, Identifiers.alertDetailStarted)
    for identifier in [Identifiers.alertDetailAck, Identifiers.alertDetailLabels, Identifiers.alertDetailLabel(0),
                       Identifiers.alertDetailAnnotation(0), Identifiers.alertDetailRouting,
                       Identifiers.alertDetailRoutingExpected, Identifiers.alertDetailRoutingActual,
                       Identifiers.alertDetailHistory, Identifiers.alertDetailRelated,
                       Identifiers.alertDetailRelatedRow(0)] {
      MonitoringUI.reveal(app, identifier)
    }
    XCTAssertFalse(app.element(Identifiers.alertDetailRoutingMismatch).exists, "a matched route reads as a mismatch")
    XCTAssertFalse(app.element(Identifiers.alertDetailOpenAlerts).exists, "an active alert offers the jump")

    // A silenced alert also shows its matching silence.
    MonitoringUI.back(app)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.silenced)
    MonitoringUI.reveal(app, Identifiers.alertDetailSilence(0))
    XCTAssertFalse(app.element(Identifiers.alertDetailSilencesMissing).exists, "a resolved silence reads as missing")
  }

  /// A long annotation stays fully visible at the largest accessibility size.
  @MainActor
  func testLongAnnotationAtAX5() async throws {
    let harness = try await MockHarness.start(self)
    let ending = "END-OF-ANNOTATION-MARKER"
    let long = String(repeating: "host-001.example.net stopped answering node exporter scrapes. ", count: 8) + ending
    try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { index, alert in
        if index == 0 { alert["annotations"] = ["summary": long] }
      }
    }, for: .alerts)
    let app = try await MonitoringUI.launchLive(harness) { $0.contentSize = .ax5 }
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)

    let annotation = MonitoringUI.reveal(app, Identifiers.alertDetailAnnotation(0))
    XCTAssertTrue(annotation.label.contains(long), "the annotation is cut: \(annotation.label)")
    let window = app.windows.firstMatch.frame
    XCTAssertGreaterThanOrEqual(annotation.frame.minX, window.minX - 1, "the annotation starts off screen")
    XCTAssertLessThanOrEqual(annotation.frame.maxX, window.maxX + 1, "the annotation runs off screen")
    XCTAssertGreaterThan(annotation.frame.height, 200, "the annotation is clipped to a few lines")
  }

  /// An alert with no target says so in the related section.
  @MainActor
  func testNoTargetRelated() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.noTarget)
    XCTAssertTrue(MonitoringUI.expect(app, Identifiers.alertDetailTarget).label.contains("No target"))
    MonitoringUI.reveal(app, Identifiers.alertDetailRelatedNoTarget)
  }

  /// A silence id the payload does not carry is counted as missing.
  @MainActor
  func testMissingSilencesCount() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        if alert["fingerprint"] as? String == Self.silenced {
          alert["silencedBy"] = ["00000000-0000-4000-8000-000000000001", "00000000-0000-4000-8000-0000000000ff"]
        }
      }
    }, for: .alerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.silenced)
    MonitoringUI.reveal(app, Identifiers.alertDetailSilence(0))
    let missing = MonitoringUI.reveal(app, Identifiers.alertDetailSilencesMissing)
    XCTAssertTrue(missing.label.contains("1"), "missing count: \(missing.label)")
  }

  /// A receiver list that misses the declared channel is a mismatch; a severity with no override is not declared.
  @MainActor
  func testRoutingMismatchAndNotDeclared() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        if alert["fingerprint"] as? String == Self.hostDown { alert["receivers"] = ["pager"] }
      }
    }, for: .alerts)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    let mismatch = MonitoringUI.reveal(app, Identifiers.alertDetailRoutingMismatch)
    XCTAssertTrue(mismatch.label.contains("ops-chat"), "the mismatch does not name the missing channel: \(mismatch.label)")
    XCTAssertFalse(app.element(Identifiers.alertDetailRoutingNotDeclared).exists, "a declared route reads as undeclared")

    MonitoringUI.back(app)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.noTarget)
    MonitoringUI.reveal(app, Identifiers.alertDetailRoutingNotDeclared)
    XCTAssertFalse(app.element(Identifiers.alertDetailRoutingMismatch).exists, "an undeclared route reads as a mismatch")
  }

  /// "Not acknowledged" without an ack; who, when and the note with one.
  @MainActor
  func testAcknowledgement() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.edited(.alerts) { body in
      MonitoringUI.editEach(&body, "alerts") { _, alert in
        if alert["fingerprint"] as? String == Self.silenced {
          alert["ack"] = ["at": "2025-12-31T23:58:00.000Z", "by": "Example Operator", "note": "Looking into it"]
        }
      }
    }, for: .alerts)
    let app = try await MonitoringUI.launchLive(harness)

    try MonitoringUI.openAlertDetail(app, fingerprint: Self.hostDown)
    let none = MonitoringUI.reveal(app, Identifiers.alertDetailAck)
    XCTAssertTrue(MonitoringUI.label(app, containing: "Not acknowledged").exists,
                  "no 'Not acknowledged': \(none.debugDescription)")

    MonitoringUI.back(app)
    try MonitoringUI.openAlertDetail(app, fingerprint: Self.silenced)
    let by = MonitoringUI.reveal(app, Identifiers.alertDetailAckBy)
    XCTAssertTrue(by.label.contains("Example Operator"), "ack by: \(by.label)")
    XCTAssertTrue(MonitoringUI.label(app, containing: "Looking into it").exists, "the ack note is not shown")
    XCTAssertFalse(MonitoringUI.label(app, containing: "Not acknowledged").exists, "an acked alert reads unacked")
  }
}
