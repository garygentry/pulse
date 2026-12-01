import XCTest
import PulseKit
import PulseMock

/// The Timeline section against the mock: problem-first lanes, the range picker, pause and resume, the
/// out-of-history notice, the empty state, stale and unreachable data kept on screen, one VoiceOver element per lane
/// and per interval, and the jumps a lane or an interval opens.
///
/// The live window follows the wall clock while the contract fixtures are dated 2026-01-01, so every test serves the
/// alert history with its timestamps moved to now (`MonitoringUI.editedNow`).
final class TimelineUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  // MARK: Lanes

  /// With the typical history moved to now, the hosts appear in the parity fixture's problem-first order.
  @MainActor
  func testProblemFirst() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.editedNow(.historyAlerts), for: .historyAlerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    let expected = ["host-001.example.net", "host-002.example.net", "host-003.example.net"]
    for (index, name) in expected.enumerated() {
      let lane = Self.lane(app, Identifiers.timelineHostLane(index))
      XCTAssertTrue(lane.waitForExistence(timeout: 10), "no host lane \(index)")
      MonitoringUI.expectMatch(lane, NSPredicate(format: "label BEGINSWITH %@", name))
    }
  }

  /// When only the last host in model order has a problem, its lane comes first and the rest keep model order.
  @MainActor
  func testProblemFirstMovesProblemHost() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try Self.history(alertname: "HostDown", host: "host-003.example.net"),
                                   for: .historyAlerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    let expected = ["host-003.example.net", "host-001.example.net", "host-002.example.net"]
    for (index, name) in expected.enumerated() {
      MonitoringUI.expectMatch(Self.lane(app, Identifiers.timelineHostLane(index)),
                               NSPredicate(format: "label BEGINSWITH %@", name))
    }
  }

  /// The range picker offers exactly the alert history's ranges and starts on 24 hours.
  @MainActor
  func testRangePicker() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    let picker = app.segmentedControls[Identifiers.timelineRange]
    XCTAssertTrue(picker.waitForExistence(timeout: 5), "no range picker")
    let labels = picker.buttons.allElementsBoundByIndex.map(\.label)
    XCTAssertEqual(labels.count, 4, "ranges: \(labels)")
    // A segment reads its spoken label ("24 hours") or its short text ("24h"), whichever SwiftUI exposes.
    let expected = [("1 hour", "1h"), ("6 hours", "6h"), ("24 hours", "24h"), ("7 days", "7d")]
    for (label, names) in zip(labels, expected) {
      XCTAssertTrue(label == names.0 || label == names.1, "range \(label), expected \(names.0)")
    }
    let selected = picker.buttons.allElementsBoundByIndex.filter(\.isSelected).map(\.label)
    XCTAssertEqual(selected.count, 1, "selected ranges: \(selected)")
    XCTAssertTrue(selected.first == "24 hours" || selected.first == "24h", "default range: \(selected)")
  }

  /// Pause freezes the window ("Showing until …", "Paused — resume live"); resume returns to "Live".
  @MainActor
  func testPauseResume() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    let state = MonitoringUI.expect(app, Identifiers.timelineLiveState)
    MonitoringUI.expectMatch(state, NSPredicate(format: "label CONTAINS %@", "Live"))
    let toggle = app.buttons[Identifiers.timelinePauseToggle]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no pause toggle")
    XCTAssertEqual(toggle.label, "Pause")

    toggle.tap()
    MonitoringUI.expectMatch(state, NSPredicate(format: "label BEGINSWITH %@", "Showing until"))
    MonitoringUI.expectMatch(toggle, NSPredicate(format: "label == %@", "Paused — resume live"))
    XCTAssertFalse(app.element(Identifiers.timelineOutOfHistory).exists, "a window paused now is out of history")

    toggle.tap()
    MonitoringUI.expectMatch(state, NSPredicate(format: "label CONTAINS %@ AND NOT label CONTAINS %@", "Live",
                                                "Showing until"))
    MonitoringUI.expectMatch(toggle, NSPredicate(format: "label == %@", "Pause"))
  }

  /// A paused window seeded 90 000 s in the past is older than the 24-hour history: the out-of-history notice.
  @MainActor
  func testOutOfHistory() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness) { $0.timelinePausedOffset = 90000 }
    try MonitoringUI.showTimeline(app)

    MonitoringUI.expect(app, Identifiers.timelineOutOfHistory)
    MonitoringUI.expectMatch(app.element(Identifiers.timelineLiveState),
                             NSPredicate(format: "label BEGINSWITH %@", "Showing until"))
  }

  /// No targets and no domains: the Timeline's empty state, never lanes.
  @MainActor
  func testEmpty() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.select(scenario: "empty", for: .timeline)
    try await harness.select(scenario: "empty", for: .overview)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app, lane: nil)

    MonitoringUI.expect(app, Identifiers.timelineEmpty, timeout: 15)
    XCTAssertFalse(Self.lane(app, Identifiers.timelineHostLane(0)).exists, "the empty Timeline shows a lane")
  }

  /// A silent stream turns the chrome stale while the lanes stay.
  @MainActor
  func testStaleKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    try await harness.primary.apply(.silent)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.warn, timeout: 30)
    XCTAssertTrue(banner.label.contains(StateText.staleTitle), "banner: \(banner.label)")
    XCTAssertTrue(Self.lane(app, Identifiers.timelineHostLane(0)).exists, "stale dropped the lanes")
    XCTAssertTrue(Self.lane(app, Identifiers.timelineHostLane(2)).exists, "stale dropped the lanes")
  }

  /// An unreachable server: the chrome says so while the lanes stay.
  @MainActor
  func testUnreachableKeepsData() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    try await harness.primary.apply(.unreachable)
    let banner = MonitoringUI.expectBanner(app, tone: StateText.Tone.danger, timeout: 45)
    XCTAssertTrue(banner.label.contains(StateText.unreachableTitle), "banner: \(banner.label)")
    XCTAssertTrue(Self.lane(app, Identifiers.timelineHostLane(0)).exists, "unreachable dropped the lanes")
  }

  /// One accessibility element per lane, each with a non-empty value and the adjustable trait, and one element per
  /// swimlane interval.
  @MainActor
  func testLaneElements() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try MonitoringUI.editedNow(.historyAlerts), for: .historyAlerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)
    app.buttons[Identifiers.timelineHostDisclosure(0)].firstMatch.tap()
    XCTAssertTrue(Self.lane(app, Identifiers.timelineServiceLane(0, 0)).waitForExistence(timeout: 5),
                  "expanding host 0 showed no service lane")

    for identifier in [Identifiers.timelineHostLane(0), Identifiers.timelineHostLane(1),
                       Identifiers.timelineHostLane(2), Identifiers.timelineServiceLane(0, 0)] {
      let matches = app.descendants(matching: .any).matching(identifier: identifier)
      XCTAssertEqual(matches.count, 1, "\(identifier) is not exactly one element")
      let lane = matches.firstMatch
      let value = lane.value as? String ?? ""
      XCTAssertFalse(value.isEmpty, "\(identifier) has no value")
      XCTAssertTrue(try Self.isAdjustable(lane), "\(identifier) is not adjustable")
    }

    // The typical history has one warning, one unknown-severity and two critical intervals in the window.
    MonitoringUI.reveal(app, Identifiers.timelineSwimRow("critical"))
    for (severity, count) in [("critical", 2), ("warning", 1), ("unknown", 1)] {
      await MonitoringUI.expectCount(app, prefix: "timeline.swimlane.interval.\(severity).", count)
    }
    await MonitoringUI.expectCount(app, prefix: Identifiers.timelineIntervalPrefix, 4)
    let first = app.descendants(matching: .any).matching(identifier: Identifiers.timelineInterval("critical", 0))
      .firstMatch
    XCTAssertTrue(first.label.contains("HostDown"), "interval label: \(first.label)")
  }

  // MARK: Navigation

  /// A host lane opens that host's target detail.
  @MainActor
  func testHostLaneOpensTargetDetail() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    // Tap the label column: a tap on the plot places the scrub cursor instead of navigating.
    Self.lane(app, Identifiers.timelineHostLane(0)).coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.25)).tap()
    MonitoringUI.expect(app, Identifiers.targetDetailRoot)
    XCTAssertTrue(app.navigationBars["host-001.example.net"].waitForExistence(timeout: 5)
                    || MonitoringUI.label(app, containing: "host-001.example.net").exists,
                  "target detail is not for host-001")
  }

  /// A tap on a host lane's plot shows the scrub readout without navigating; a tap on the cursor removes it.
  @MainActor
  func testPlotTapPlacesAndRemovesCursor() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    let readouts = app.staticTexts.matching(NSPredicate(format: "label CONTAINS[c] ' at '"))
    let before = readouts.count
    let plot = Self.lane(app, Identifiers.timelineHostLane(0)).coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.5))
    plot.tap()
    XCTAssertTrue(waitFor { readouts.count > before }, "a plot tap showed no scrub readout")
    XCTAssertFalse(app.element(Identifiers.targetDetailRoot).exists, "a plot tap opened target detail")

    plot.tap()
    XCTAssertTrue(waitFor { readouts.count == before }, "a tap on the cursor did not remove the readout")
    XCTAssertFalse(app.element(Identifiers.targetDetailRoot).exists, "a tap on the cursor opened target detail")
  }

  @MainActor private func waitFor(_ condition: () -> Bool, timeout: Duration = .seconds(5)) -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
      if condition() { return true }
      RunLoop.current.run(until: Date().addingTimeInterval(0.1))
    }
    return condition()
  }

  /// A domain lane is not a button and its value is the lane's summary.
  @MainActor
  func testDomainLaneIsNotAButton() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    let header = MonitoringUI.reveal(app, Identifiers.timelineDomainsDisclosure)
    header.tap()
    let lane = MonitoringUI.reveal(app, Self.lane(app, Identifiers.timelineDomainLane(0)), named: "domain lane 0")
    XCTAssertNotEqual(lane.elementType, .button, "a domain lane is a button")
    XCTAssertTrue(lane.label.hasPrefix("example.com"), "domain lane label: \(lane.label)")
    XCTAssertFalse((lane.value as? String ?? "").isEmpty, "the domain lane announces no summary")
    lane.tap()
    XCTAssertFalse(app.element(Identifiers.targetDetailRoot).waitForExistence(timeout: 2),
                   "tapping a domain lane navigated")
  }

  /// An interval with exactly one matching firing alert opens that alert's detail.
  @MainActor
  func testIntervalWithOneAlertOpensDetail() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try Self.history(alertname: "HostDown", host: "host-001.example.net"),
                                   for: .historyAlerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    try Self.tapMiddleInterval(app, severity: "critical")
    MonitoringUI.expect(app, Identifiers.alertDetailRoot)
    XCTAssertEqual(MonitoringUI.expect(app, Identifiers.alertDetailName).label, "HostDown")
  }

  /// An interval no firing alert matches switches to Alerts › Firing filtered to the interval's target.
  @MainActor
  func testIntervalWithNoAlertOpensFilteredAlerts() async throws {
    let harness = try await MockHarness.start(self)
    try await harness.overrideBody(try Self.history(alertname: "DiskFull", host: "host-001.example.net"),
                                   for: .historyAlerts)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)

    try Self.tapMiddleInterval(app, severity: "critical")
    MonitoringUI.expect(app, Identifiers.alertsRoot)
    let filters = app.buttons[Identifiers.alertsFilters]
    XCTAssertTrue(filters.waitForExistence(timeout: 5), "no filter button")
    MonitoringUI.expectMatch(filters, NSPredicate(format: "label == %@", "Filters (1)"))
    // The typical alerts fixture has two alerts on host-001 (HostDown and HostDiskFilling) and none named DiskFull.
    await MonitoringUI.expectCount(app, prefix: "alerts.firing.row.", 2)
    XCTAssertTrue(app.element(Identifiers.alertsFiringRow(0)).label.contains("HostDown"))
  }

  /// `timeline?sel=` expands the selected service's host and scrolls the lane into view.
  @MainActor
  func testSelectionRouteScrollsToLane() async throws {
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.showTimeline(app)
    XCTAssertFalse(Self.lane(app, Identifiers.timelineServiceLane(2, 0)).exists, "hosts start expanded")

    try MonitoringUI.open(app, "timeline?sel=svc:host-003.example.net/web")
    let services = app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND label BEGINSWITH %@", "timeline.lane.service.2.", "web,"))
    let lane = services.firstMatch
    XCTAssertTrue(lane.waitForExistence(timeout: 10), "the selected service lane is not shown")
    MonitoringUI.expectMatch(lane, NSPredicate(format: "hittable == true"))
  }

  // MARK: Helpers

  /// The first element with `identifier` (a navigable lane can surface as a link and its content).
  @MainActor static func lane(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
    app.descendants(matching: .any).matching(identifier: identifier).firstMatch
  }

  /// The alert history with one critical lane for `alertname` on `host`, firing for the two hours around the middle
  /// of the 24-hour window, so its swimlane interval sits at the canvas centre.
  nonisolated static func history(alertname: String, host: String) throws -> Data {
    try MonitoringUI.edited(.historyAlerts) { body in
      let now = Date.now
      let iso = ISO8601DateFormatter()
      iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      body["fetchedAt"] = iso.string(from: now)
      body["range"] = "24h"
      body["lanes"] = [[
        "alertname": alertname, "attribution": "matched", "id": "sha256:lane-under-test",
        "intervals": [["start": iso.string(from: now.addingTimeInterval(-13 * 3600)),
                       "end": iso.string(from: now.addingTimeInterval(-11 * 3600)),
                       "provenance": "vmalert", "state": "firing"]],
        // host-001's instance matches the typical alerts fixture's HostDown alert, so that lane has one match.
        "labels": ["alertname": alertname, "host": host, "instance": host == "host-001.example.net"
                     ? "192.0.2.1:9100" : NSNull(), "service": NSNull(), "severity": "critical"] as [String: Any],
        "provenance": "vmalert", "severity": "critical",
        "target": ["id": "host:\(host)", "kind": "host"],
      ] as [String: Any]]
    }
  }

  /// Taps the centre of `severity`'s first sub-lane canvas (the row's bottom strip, inside its horizontal padding).
  @MainActor static func tapMiddleInterval(_ app: XCUIApplication, severity: String, file: StaticString = #filePath,
                                line: UInt = #line) throws {
    let row = MonitoringUI.reveal(app, lane(app, Identifiers.timelineSwimRow(severity)),
                                  named: Identifiers.timelineSwimRow(severity), file: file, line: line)
    let interval = lane(app, Identifiers.timelineInterval(severity, 0))
    XCTAssertTrue(interval.waitForExistence(timeout: 10), "no \(severity) interval", file: file, line: line)
    let frame = row.frame
    let origin = row.coordinate(withNormalizedOffset: .zero)
    origin.withOffset(CGVector(dx: frame.width / 2, dy: frame.height - 6)).tap()
  }

  /// Whether `element` carries the adjustable accessibility trait. XCUIElement exposes no trait query, so this reads
  /// the snapshot's private `traits` bit mask (UIAccessibilityTraitAdjustable is 1 << 12); a slider type also counts.
  @MainActor static func isAdjustable(_ element: XCUIElement) throws -> Bool {
    if element.elementType == .slider { return true }
    let snapshot = try element.snapshot() as AnyObject
    guard snapshot.responds(to: NSSelectorFromString("traits")),
          let traits = snapshot.value(forKey: "traits") as? UInt64 else {
      XCTFail("the element snapshot exposes no traits")
      return false
    }
    return traits & (1 << 12) != 0
  }
}
