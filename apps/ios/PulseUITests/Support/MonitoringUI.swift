import Foundation
import XCTest
import PulseKit
import PulseMock

/// Shared steps for the monitoring UI suites: edited fixture bodies, launching live, opening routes and details,
/// and the waits the suites repeat. Every wait is an element expectation or a deadline poll, never a fixed sleep.
@MainActor
enum MonitoringUI {
  // MARK: Fixtures

  /// The `typical` (or `scenario`) response fixture for `operation` as a mutable JSON object.
  nonisolated static func fixture(_ operation: MockOperation, scenario: String = "typical",
                      file: StaticString = #filePath, line: UInt = #line) throws -> [String: Any] {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: operation.contractOperation, kind: .response, scenario: scenario)
    let object = try JSONSerialization.jsonObject(with: catalog.data(for: entry))
    return try XCTUnwrap(object as? [String: Any], "\(entry.path) is not a JSON object", file: file, line: line)
  }

  /// The fixture for `operation` after `edit`, serialised for `overrideBody`.
  nonisolated static func edited(_ operation: MockOperation, scenario: String = "typical",
                     _ edit: (inout [String: Any]) throws -> Void) throws -> Data {
    var object = try fixture(operation, scenario: scenario)
    try edit(&object)
    return try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
  }

  /// The max-size estate body with `hosts` hosts of `servicesPerHost` services each, at the contract's
  /// 100-host / 300-service cap by default. The max-size fixture declares no hosts, so each host and service is a copy
  /// of the typical estate's first host and service with a unique name.
  nonisolated static func estateAtHostCap(hosts: Int = 100, servicesPerHost: Int = 3) throws -> Data {
    let typical = try XCTUnwrap(fixture(.estate)["estate"] as? [String: Any], "typical estate has no estate object")
    let host = try XCTUnwrap((typical["hosts"] as? [[String: Any]])?.first, "typical estate has no host")
    let service = try XCTUnwrap((typical["services"] as? [[String: Any]])?.first, "typical estate has no service")
    return try edited(.estate, scenario: "max-size") { body in
      var estate = body["estate"] as? [String: Any] ?? [:]
      var hostList: [Any] = []
      var serviceList: [Any] = []
      for h in 1...hosts {
        let name = String(format: "host-%03d.example.net", h)
        hostList.append(try renamed(host, [("host-001.example.net", name)]))
        for s in 1...servicesPerHost {
          let svc = String(format: "svc-%03d", (h - 1) * servicesPerHost + s)
          serviceList.append(try renamed(service, [("host-001.example.net", name), ("svc-001", svc)]))
        }
      }
      estate["hosts"] = hostList
      estate["services"] = serviceList
      body["estate"] = estate
    }
  }

  /// `object` with every occurrence of each `from` string replaced by its `to`, through its JSON text.
  private nonisolated static func renamed(_ object: [String: Any], _ pairs: [(String, String)]) throws -> [String: Any] {
    var text = String(decoding: try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes]),
                      as: UTF8.self)
    for (from, to) in pairs { text = text.replacingOccurrences(of: from, with: to) }
    return try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
  }

  /// Edits the array of objects at `key` in place.
  nonisolated static func editEach(_ object: inout [String: Any], _ key: String,
                       _ edit: (Int, inout [String: Any]) -> Void) {
    var items = object[key] as? [[String: Any]] ?? []
    for index in items.indices { edit(index, &items[index]) }
    object[key] = items
  }

  /// The contract fixtures' generation instant, `2026-01-01T00:00:00Z`, which their timestamps are relative to.
  nonisolated static let fixtureEpoch = Date(timeIntervalSince1970: 1_767_225_600)

  /// `value` with every ISO-8601 timestamp string moved by `seconds` (whole minutes keep windows aligned). Used to
  /// bring alert-history intervals into the live Timeline window, which follows the wall clock.
  nonisolated static func shiftingTimestamps(_ value: Any, by seconds: TimeInterval) -> Any {
    switch value {
    case let string as String:
      let parser = ISO8601DateFormatter()
      parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
      guard string.count == 24, let date = parser.date(from: string) else { return string }
      return parser.string(from: date.addingTimeInterval(seconds))
    case let array as [Any]:
      return array.map { shiftingTimestamps($0, by: seconds) }
    case let object as [String: Any]:
      return object.mapValues { shiftingTimestamps($0, by: seconds) }
    default:
      return value
    }
  }

  /// Seconds from the fixture epoch to the current minute, so a shifted fixture's `fetchedAt` reads as now.
  nonisolated static func secondsToNow() -> TimeInterval {
    (Date.now.timeIntervalSince(fixtureEpoch) / 60).rounded(.down) * 60
  }

  /// The `scenario` fixture for `operation`, edited, with every timestamp moved to now, serialised.
  nonisolated static func editedNow(_ operation: MockOperation, scenario: String = "typical",
                                    _ edit: (inout [String: Any]) throws -> Void = { _ in }) throws -> Data {
    var object = try fixture(operation, scenario: scenario)
    try edit(&object)
    let shifted = shiftingTimestamps(object, by: secondsToNow())
    return try JSONSerialization.data(withJSONObject: shifted, options: [.sortedKeys])
  }

  /// The fingerprints of the `typical` alerts fixture, in server order.
  nonisolated static func typicalAlertFingerprints() throws -> [String] {
    let alerts = try fixture(.alerts)["alerts"] as? [[String: Any]] ?? []
    return alerts.compactMap { $0["fingerprint"] as? String }
  }

  // MARK: Launch

  /// Launches against `harness` (every mock, the last one active) and waits for the Overview with the chrome live.
  static func launchLive(_ harness: MockHarness, configure: (inout LaunchConfiguration) -> Void = { _ in },
                         file: StaticString = #filePath, line: UInt = #line) async throws -> XCUIApplication {
    var configuration = LaunchConfiguration(mockServers: harness.mocks.map(\.baseURL))
    configure(&configuration)
    let app = AppLauncher.launch(configuration)
    try await waitForLive(app, file: file, line: line)
    return app
  }

  /// Waits for the Overview root and the chrome's live state.
  static func waitForLive(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async throws {
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 20), "the Overview is not shown",
                  file: file, line: line)
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 5), "the chrome has no server button", file: file, line: line)
    try await expectAttribute(chrome, NSPredicate(format: "label CONTAINS %@", StateText.live), timeout: 15,
                              description: "contain '\(StateText.live)'", file: file, line: line)
  }

  // MARK: Navigation

  /// Opens `pulse://open/<pathAndQuery>`.
  static func open(_ app: XCUIApplication, _ pathAndQuery: String, file: StaticString = #filePath,
                   line: UInt = #line) throws {
    app.open(try XCTUnwrap(URL(string: "pulse://open/\(pathAndQuery)"), file: file, line: line))
  }

  /// Delivers `pulse://open/<pathAndQuery>` to the RUNNING app through the system, as a link tapped elsewhere would.
  /// `XCUIApplication.open(_:)` relaunches the app (with its launch arguments, so a reset launch gets a fresh saved
  /// list with new server ids), so a link that must reach the current session, its filters or its server uses this.
  static func deliver(_ app: XCUIApplication, _ pathAndQuery: String, file: StaticString = #filePath,
                      line: UInt = #line) throws {
    XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: "pulse://open/\(pathAndQuery)"), file: file, line: line))
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app is not in the foreground after the link",
                  file: file, line: line)
  }

  /// Opens alert detail for `fingerprint` through its route and waits for the detail root.
  static func openAlertDetail(_ app: XCUIApplication, fingerprint: String, file: StaticString = #filePath,
                              line: UInt = #line) throws {
    try open(app, "alert?fp=\(fingerprint)", file: file, line: line)
    expect(app, Identifiers.alertDetailRoot, timeout: 10, file: file, line: line)
  }

  /// Shows the Alerts section on `tab` ("Firing", "Catalog" or "Silences") and waits for its list.
  static func showAlerts(_ app: XCUIApplication, tab: String = "Firing", list: String = Identifiers.alertsFiringList,
                         file: StaticString = #filePath, line: UInt = #line) throws {
    try app.sectionTab("alerts", file: file, line: line).tap()
    expect(app, Identifiers.alertsRoot, timeout: 10, file: file, line: line)
    let segment = app.segmentedControls.firstMatch.buttons[tab]
    XCTAssertTrue(segment.waitForExistence(timeout: 5), "no '\(tab)' tab", file: file, line: line)
    if !segment.isSelected { segment.tap() }
    expect(app, list, timeout: 10, file: file, line: line)
  }

  /// Opens target detail for `kind` (`host` or `service`) and `id` through its route and waits for the detail root.
  static func openTarget(_ app: XCUIApplication, kind: String, id: String, file: StaticString = #filePath,
                         line: UInt = #line) throws {
    try open(app, "target?kind=\(kind)&id=\(id)", file: file, line: line)
    expect(app, Identifiers.targetDetailRoot, timeout: 10, file: file, line: line)
  }

  /// Shows the Estate section on `tab` ("Inventory", "Coverage" or "Findings").
  static func showEstate(_ app: XCUIApplication, tab: String = "Inventory", file: StaticString = #filePath,
                         line: UInt = #line) throws {
    try app.sectionTab("estate", file: file, line: line).tap()
    expect(app, Identifiers.estateRoot, timeout: 10, file: file, line: line)
    selectSegment(app, Identifiers.estateTabs, tab, file: file, line: line)
  }

  /// Taps `segment` of the segmented picker `identifier` unless it is already selected.
  /// At accessibility text sizes the picker is a menu button instead: it is opened and `segment` chosen from it
  /// unless the button already shows it.
  static func selectSegment(_ app: XCUIApplication, _ identifier: String, _ segment: String,
                            file: StaticString = #filePath, line: UInt = #line) {
    let segmented = app.segmentedControls[identifier]
    let menu = app.buttons[identifier]
    let deadline = Date.now.addingTimeInterval(10)
    while !segmented.exists && !menu.exists && Date.now < deadline { _ = segmented.waitForExistence(timeout: 0.5) }
    if !segmented.exists && menu.exists {
      let shown = "\(menu.label) \(menu.value as? String ?? "")"
      if shown.contains(segment) { return }
      menu.tap()
      let option = app.buttons.matching(NSPredicate(format: "label == %@", segment)).firstMatch
      XCTAssertTrue(option.waitForExistence(timeout: 5), "no '\(segment)' in the \(identifier) menu", file: file,
                    line: line)
      option.tap()
      XCTAssertTrue(option.waitForNonExistence(timeout: 5), "the \(identifier) menu stayed open", file: file,
                    line: line)
      return
    }
    let button = segmented.buttons[segment]
    XCTAssertTrue(button.waitForExistence(timeout: 10), "no '\(segment)' in \(identifier)", file: file, line: line)
    if !button.isSelected { button.tap() }
  }

  /// Shows the Timeline section and waits for its first host lane (or `lane`).
  static func showTimeline(_ app: XCUIApplication, lane: String? = Identifiers.timelineHostLane(0),
                           file: StaticString = #filePath, line: UInt = #line) throws {
    try app.sectionTab("timeline", file: file, line: line).tap()
    expect(app, Identifiers.timelineRoot, timeout: 10, file: file, line: line)
    if let lane { expect(app, lane, timeout: 15, file: file, line: line) }
  }

  /// Taps the back button of the frontmost navigation bar.
  static func back(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let button = app.navigationBars.buttons.element(boundBy: 0)
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no back button", file: file, line: line)
    button.tap()
  }

  /// Switches the active server through the chrome's quick switcher to the mock on `port`.
  static func switchServer(_ app: XCUIApplication, toPort port: Int, file: StaticString = #filePath,
                           line: UInt = #line) {
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 5), "the chrome has no server button", file: file, line: line)
    chrome.tap()
    XCTAssertTrue(app.buttons[Identifiers.switcherDone].waitForExistence(timeout: 5), "the switcher did not open",
                  file: file, line: line)
    let rows = app.serverRows(port: port)
    XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 10), "no row for port \(port)", file: file, line: line)
    (rows.allElementsBoundByIndex.first { $0.isHittable } ?? rows.firstMatch).tap()
    XCTAssertTrue(app.buttons[Identifiers.switcherDone].waitForNonExistence(timeout: 15),
                  "the switcher did not close after switching", file: file, line: line)
  }

  // MARK: Queries and waits

  /// Fails with `identifier` in the message unless the element appears within `timeout`.
  @discardableResult
  static func expect(_ app: XCUIApplication, _ identifier: String, timeout: TimeInterval = 10,
                     file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
    let element = app.element(identifier)
    XCTAssertTrue(element.waitForExistence(timeout: timeout), "\(identifier) did not appear", file: file, line: line)
    return element
  }

  /// Scrolls the frontmost scroll view until `identifier` is on screen (lazy stacks build rows only near the visible
  /// area) and returns it; fails with the identifier when it never appears.
  @discardableResult
  static func reveal(_ app: XCUIApplication, _ identifier: String, file: StaticString = #filePath,
                     line: UInt = #line) -> XCUIElement {
    reveal(app, app.element(identifier), named: identifier, file: file, line: line)
  }

  /// `reveal(_:_:)` for an element from any query.
  @discardableResult
  static func reveal(_ app: XCUIApplication, _ element: XCUIElement, named name: String,
                     file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
    for _ in 0..<10 {
      if element.exists && element.isHittable { return element }
      app.swipeUp()
    }
    XCTAssertTrue(element.waitForExistence(timeout: 5), "\(name) did not appear", file: file, line: line)
    return element
  }

  /// Elements whose identifier starts with `prefix`.
  static func elements(_ app: XCUIApplication, prefix: String) -> XCUIElementQuery {
    app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix))
  }

  /// The number of distinct identifiers starting with `prefix` (SwiftUI can expose one row as nested elements).
  static func distinctCount(_ app: XCUIApplication, prefix: String) -> Int {
    Set(elements(app, prefix: prefix).allElementsBoundByIndex.map(\.identifier)).count
  }

  /// Waits until exactly `count` distinct identifiers start with `prefix`.
  static func expectCount(_ app: XCUIApplication, prefix: String, _ count: Int, timeout: TimeInterval = 10,
                          file: StaticString = #filePath, line: UInt = #line) async {
    let deadline = ContinuousClock.now + .seconds(timeout)
    var seen = distinctCount(app, prefix: prefix)
    while seen != count && ContinuousClock.now < deadline {
      await Task.yield()
      seen = distinctCount(app, prefix: prefix)
    }
    XCTAssertEqual(seen, count, "\(prefix)* count", file: file, line: line)
  }

  /// Any element whose label contains `text`.
  static func label(_ app: XCUIApplication, containing text: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
  }

  /// Waits until no element's label contains `text`.
  static func expectNoLabel(_ app: XCUIApplication, containing text: String, timeout: TimeInterval = 10,
                            file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(label(app, containing: text).waitForNonExistence(timeout: timeout),
                  "an element still reads '\(text)'", file: file, line: line)
  }

  /// Waits until `element`'s attributes match `predicate`.
  static func expectMatch(_ element: XCUIElement, _ predicate: NSPredicate, timeout: TimeInterval = 10,
                          file: StaticString = #filePath, line: UInt = #line) {
    let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
    let result = XCTWaiter().wait(for: [expectation], timeout: timeout)
    XCTAssertEqual(result, .completed, "\(element.identifier) never matched \(predicate): \(element.label) / "
                   + "\(String(describing: element.value))", file: file, line: line)
  }

  /// Waits until the Alerts toolbar's filter button reads `title` ("Filters" or "Filters (N)").
  static func expectFilterButton(_ app: XCUIApplication, _ title: String, file: StaticString = #filePath,
                                 line: UInt = #line) async throws {
    let button = app.buttons[Identifiers.alertsFilters]
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no Filters button", file: file, line: line)
    try await expectAttribute(button, NSPredicate(format: "label == %@", title), timeout: 5,
                              description: "be '\(title)'", file: file, line: line)
  }

  /// `server=<ServerID>` naming the saved server for the mock on `port` in a link. Server ids are generated when a
  /// server is saved, so the id is read from the switcher row's `server.row.<ServerID>` identifier. (The Router's
  /// `url=` selector only accepts HTTPS non-loopback addresses, which a local mock never has.)
  static func serverParam(_ app: XCUIApplication, port: Int, file: StaticString = #filePath,
                          line: UInt = #line) throws -> String {
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 5), "the chrome has no server button", file: file, line: line)
    chrome.tap()
    let done = app.buttons[Identifiers.switcherDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the switcher did not open", file: file, line: line)
    let row = app.serverRows(port: port).firstMatch
    XCTAssertTrue(row.waitForExistence(timeout: 10), "no row for port \(port)", file: file, line: line)
    let id = String(row.identifier.dropFirst(Identifiers.serverRowPrefix.count))
    done.tap()
    XCTAssertTrue(done.waitForNonExistence(timeout: 10), "the switcher did not close", file: file, line: line)
    return "server=\(try XCTUnwrap(id.isEmpty ? nil : id, "row \(row.identifier) names no id", file: file, line: line))"
  }

  /// Answers the Router's "Switch server?" question with `button` ("Switch" or "Cancel"; when the cancel-role button
  /// is not drawn, the dialog is dismissed by a tap outside it, which the Router treats as declining).
  static func answerSwitch(_ app: XCUIApplication, _ button: String, file: StaticString = #filePath,
                           line: UInt = #line) {
    let title = app.staticTexts["Switch server?"]
    XCTAssertTrue(title.waitForExistence(timeout: 10), "no switch confirmation", file: file, line: line)
    let choice = app.buttons.matching(NSPredicate(format: "label == %@", button)).firstMatch
    if choice.waitForExistence(timeout: 5) {
      choice.tap()
    } else {
      // The dialog's cancel-role button is not drawn; dismissing it outside counts as declining.
      XCTAssertEqual(button, "Cancel", "the switch confirmation has no \(button)", file: file, line: line)
      let outside = app.element("PopoverDismissRegion")
      XCTAssertTrue(outside.exists, "the switch confirmation has no Cancel and no dismiss region",
                    file: file, line: line)
      outside.tap()
    }
    XCTAssertTrue(title.waitForNonExistence(timeout: 5), "the switch confirmation stayed", file: file, line: line)
  }

  /// Waits for the Router's "Couldn't open link" alert (`route.alert`), checks its message contains `message`, and
  /// dismisses it with OK. SwiftUI does not carry an alert's identifiers into the hierarchy, so the alert is found
  /// by its title.
  static func dismissRouteAlert(_ app: XCUIApplication, message: String, file: StaticString = #filePath,
                                line: UInt = #line) {
    let alert = app.alerts[Identifiers.routeAlertTitle]
    XCTAssertTrue(alert.waitForExistence(timeout: 10), "\(Identifiers.routeAlert) did not appear", file: file, line: line)
    let text = alert.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", message)).firstMatch
    XCTAssertTrue(text.exists, "\(Identifiers.routeAlert) does not say '\(message)'", file: file, line: line)
    alert.buttons["OK"].firstMatch.tap()
    XCTAssertTrue(alert.waitForNonExistence(timeout: 5), "the route alert stayed", file: file, line: line)
  }

  /// The Alerts tab-bar button's badge: its accessibility value ("2 items" or "2"), or `nil` when no badge shows.
  static func alertsBadge(_ app: XCUIApplication, file: StaticString = #filePath,
                          line: UInt = #line) throws -> Int? {
    let value = (try app.sectionTab("alerts", file: file, line: line).value as? String) ?? ""
    let digits = value.prefix { $0.isNumber }
    return digits.isEmpty ? nil : Int(digits)
  }

  /// Waits for the Alerts tab badge to read `count` (`nil`: no badge).
  static func expectAlertsBadge(_ app: XCUIApplication, _ count: Int?, timeout: TimeInterval = 10,
                                file: StaticString = #filePath, line: UInt = #line) async throws {
    let deadline = ContinuousClock.now + .seconds(timeout)
    var seen = try alertsBadge(app, file: file, line: line)
    while seen != count && ContinuousClock.now < deadline {
      await Task.yield()
      seen = try alertsBadge(app, file: file, line: line)
    }
    let value = (try app.sectionTab("alerts", file: file, line: line).value as? String) ?? "nil"
    XCTAssertEqual(seen, count, "Alerts tab badge (value '\(value)')", file: file, line: line)
  }

  /// Waits for the chrome banner in `tone` and returns it.
  static func expectBanner(_ app: XCUIApplication, tone: String, timeout: TimeInterval,
                           file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
    let banner = app.element(Identifiers.chromeBanner(tone: tone))
    XCTAssertTrue(banner.waitForExistence(timeout: timeout), "no chrome banner in the \(tone) tone",
                  file: file, line: line)
    return banner
  }

  // MARK: Long lists and Diagnostics

  /// Swipes the frontmost scroll view up until `footer` (a list's last element, such as its incomplete marker) is
  /// hittable, and returns it. Max-size lists are tens of thousands of points tall, so each step is a few swipes at
  /// 8000 pt/s, the fastest XCUITest delivers on the simulator (faster swipes are dropped, a `.fast` swipe moves a
  /// few rows), before the footer is queried again. Fails with `name` when it never appears.
  @discardableResult
  static func scrollToEnd(_ app: XCUIApplication, _ footer: XCUIElement, named name: String, attempts: Int = 400,
                          file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
    let screen = app.windows.firstMatch.frame
    var swipes = 0
    while swipes < attempts {
      swipes += 1
      if footer.exists {
        if footer.isHittable { return footer }
        // A non-lazy footer exists before it is on screen: approach it by its frame, never past it.
        let frame = footer.frame
        if frame.maxY < screen.minY { app.swipeDown(); continue }
        if frame.minY - screen.maxY < screen.height * 2 { app.swipeUp(); continue }
      }
      app.swipeUp(velocity: XCUIGestureVelocity(rawValue: 8000))
    }
    XCTAssertTrue(footer.exists && footer.isHittable, "\(name) did not appear at the end of the list",
                  file: file, line: line)
    return footer
  }

  /// Shows Diagnostics in the Settings tab (pushing it unless the tab still shows it) and scrolls to its
  /// "Recent read failures" section.
  static func openDiagnosticsReadFailures(_ app: XCUIApplication, file: StaticString = #filePath,
                                          line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    if !app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 2) {
      let row = app.element(Identifiers.settingsDiagnosticsRow)
      XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row", file: file, line: line)
      row.tap()
    }
    XCTAssertTrue(app.element(Identifiers.diagnosticsRequiredContract).waitForExistence(timeout: 5),
                  "Diagnostics did not open", file: file, line: line)
  }

  /// Waits (scrolling Diagnostics) until a read-failure row whose identifier starts with `prefix` appears.
  @discardableResult
  static func expectReadFailure(_ app: XCUIApplication, prefix: String, file: StaticString = #filePath,
                                line: UInt = #line) -> XCUIElement {
    let row = elements(app, prefix: prefix).firstMatch
    for _ in 0..<10 where !(row.exists && row.isHittable) { app.swipeUp() }
    XCTAssertTrue(row.waitForExistence(timeout: 10), "no Diagnostics row \(prefix)*", file: file, line: line)
    return row
  }
}

/// Steps that bring each monitoring screen and state to the front of a live app, shared by the accessibility audit
/// and the screenshot set. Every step waits for the screen's data, not its loading state. Detail screens are opened
/// with a link delivered to the running app (no relaunch).
@MainActor
enum MonitoringScreens {
  /// `typical` alert fingerprints: HostDown (critical, host target, routed by an override) and one never firing.
  static let hostDown = "0000000000000001"
  static let absentFingerprint = "0123456789abcdef"
  /// `typical` targets: a host, a service on it, and an id in neither the overview nor the estate.
  static let host001 = "host:host-001.example.net"
  static let web001 = "svc:host-001.example.net/web"
  static let absentHost = "host:absent01"
  /// The history operation of host-001's first chart.
  nonisolated static let cpuQuery = "host.cpu.utilization"
  nonisolated static let cpuHistory = MockOperation.historyTarget(query: cpuQuery)

  /// Waits until no activity indicator is shown.
  static func settle(_ app: XCUIApplication, _ name: String, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 15), "\(name) is still loading",
                  file: file, line: line)
  }

  /// The Overview; with `withData`, once it shows its last-updated time.
  static func overview(_ app: XCUIApplication, withData: Bool = true, file: StaticString = #filePath,
                       line: UInt = #line) throws {
    try app.sectionTab("overview", file: file, line: line).tap()
    MonitoringUI.expect(app, Identifiers.overviewRoot, file: file, line: line)
    settle(app, "the Overview", file: file, line: line)
    if withData { MonitoringUI.expect(app, Identifiers.overviewLastUpdated, file: file, line: line) }
  }

  static func alerts(_ app: XCUIApplication, tab: String, list: String, file: StaticString = #filePath,
                     line: UInt = #line) throws {
    try MonitoringUI.showAlerts(app, tab: tab, list: list, file: file, line: line)
    settle(app, "Alerts \(tab)", file: file, line: line)
  }

  /// Alerts Firing with the facet sheet open, expanded, with one value chosen (critical severity, set by a link) so
  /// "Clear all" is enabled: the audit cannot tell a disabled control from low contrast.
  static func facetSheet(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) async throws {
    try alerts(app, tab: "Firing", list: Identifiers.alertsFiringList, file: file, line: line)
    try MonitoringUI.deliver(app, "alerts?tab=firing&sev=critical", file: file, line: line)
    try await MonitoringUI.expectFilterButton(app, "Filters (1)", file: file, line: line)
    app.buttons[Identifiers.alertsFilters].tap()
    let done = app.buttons[Identifiers.alertsFacetSheetDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the facet sheet did not open", file: file, line: line)
    // The sheet opens at its medium detent; it is shown expanded, as a person reviewing every facet would.
    awaitStableFrame(done)
    let sheet = app.element(Identifiers.alertsFacetSheet)
    (sheet.exists ? sheet : done).swipeUp()
    awaitStableFrame(done)
  }

  /// Waits (up to five seconds) until `element`'s frame is the same on two consecutive reads: a presentation or
  /// detent animation has finished.
  static func awaitStableFrame(_ element: XCUIElement) {
    let deadline = Date.now.addingTimeInterval(5)
    var previous = element.frame
    while Date.now < deadline {
      _ = element.waitForNonExistence(timeout: 0.3)
      let frame = element.frame
      if frame == previous { return }
      previous = frame
    }
  }

  static func alertDetail(_ app: XCUIApplication, fingerprint: String, file: StaticString = #filePath,
                          line: UInt = #line) throws {
    try MonitoringUI.deliver(app, "alert?fp=\(fingerprint)", file: file, line: line)
    MonitoringUI.expect(app, Identifiers.alertDetailRoot, file: file, line: line)
    MonitoringUI.expect(app, Identifiers.alertDetailName, file: file, line: line)
    settle(app, "alert detail", file: file, line: line)
  }

  /// Alert detail for a fingerprint that is not firing.
  static func alertDetailNoLongerActive(_ app: XCUIApplication, file: StaticString = #filePath,
                                        line: UInt = #line) throws {
    try MonitoringUI.deliver(app, "alert?fp=\(absentFingerprint)", file: file, line: line)
    MonitoringUI.expect(app, Identifiers.alertDetailNoLongerActive, file: file, line: line)
    settle(app, "alert detail", file: file, line: line)
  }

  static func estate(_ app: XCUIApplication, tab: String, file: StaticString = #filePath, line: UInt = #line) throws {
    try MonitoringUI.showEstate(app, tab: tab, file: file, line: line)
    settle(app, "Estate \(tab)", file: file, line: line)
  }

  static func timeline(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
    try MonitoringUI.showTimeline(app, file: file, line: line)
    settle(app, "the Timeline", file: file, line: line)
  }

  /// The Timeline after Pause.
  static func timelinePaused(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
    try timeline(app, file: file, line: line)
    let toggle = app.buttons[Identifiers.timelinePauseToggle]
    XCTAssertTrue(toggle.waitForExistence(timeout: 5), "no pause toggle", file: file, line: line)
    toggle.tap()
    MonitoringUI.expectMatch(toggle, NSPredicate(format: "label == %@", "Paused — resume live"), file: file,
                             line: line)
  }

  static func target(_ app: XCUIApplication, kind: String, id: String, file: StaticString = #filePath,
                     line: UInt = #line) throws {
    try MonitoringUI.deliver(app, "target?kind=\(kind)&id=\(id)", file: file, line: line)
    MonitoringUI.expect(app, Identifiers.targetDetailRoot, file: file, line: line)
    settle(app, "target detail", file: file, line: line)
  }

  /// Target detail for a target in neither the overview nor the estate.
  static func targetNotInEstate(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
    try MonitoringUI.deliver(app, "target?kind=host&id=\(absentHost)", file: file, line: line)
    MonitoringUI.expect(app, Identifiers.targetDetailNotInEstate, file: file, line: line)
  }

  /// host-001's detail with its failed CPU chart on screen (the mock serves an error for `cpuHistory`). The sections
  /// above History are collapsed and the detail is back at its top, so the chart is shown with as little scrolled
  /// content under the navigation bar as the text size allows.
  static func chartFailure(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
    try target(app, kind: "host", id: host001, file: file, line: line)
    // Collapse the section headers already on screen (at AX5 the first few fill it), then bring the chart up.
    for section in ["status", "signals", "alerts", "checks", "facts", "artifacts", "services"] {
      let header = app.buttons["targetDetail.section.\(section)"]
      if header.exists && header.isHittable { header.tap() }
    }
    let failure = app.element(Identifiers.chart(cpuQuery, "failure"))
    MonitoringUI.reveal(app, failure, named: "the CPU chart failure", file: file, line: line)
  }

  /// Diagnostics, at its top, with a recent history read failure listed below (the mock serves an error for
  /// `cpuHistory`, and host-001's detail reads it). The failure row is scrolled to and checked, then the list is
  /// returned to its top: rows scrolled under the navigation bar are faded by the system's scroll-edge effect, which
  /// the audit reports as low contrast. A history failure is the one left out of "Last error".
  static func diagnosticsReadFailures(_ app: XCUIApplication, file: StaticString = #filePath,
                                      line: UInt = #line) throws {
    // Diagnostics is pushed first, so returning to the Settings tab shows it.
    try MonitoringUI.openDiagnosticsReadFailures(app, file: file, line: line)
    try target(app, kind: "host", id: host001, file: file, line: line)
    MonitoringUI.reveal(app, Identifiers.chart(cpuQuery, "failure"), file: file, line: line)
    try MonitoringUI.openDiagnosticsReadFailures(app, file: file, line: line)
    let row = MonitoringUI.elements(app, prefix: Identifiers.diagnosticsReadFailure("history.")).firstMatch
    for _ in 0..<10 where !(row.exists && row.isHittable) { app.swipeUp() }
    XCTAssertTrue(row.waitForExistence(timeout: 5), "Diagnostics lists no history read failure", file: file,
                  line: line)
    let top = app.element(Identifiers.diagnosticsRequiredContract)
    for _ in 0..<12 where !(top.exists && top.isHittable) { app.swipeDown() }
    XCTAssertTrue(top.isHittable, "Diagnostics did not return to its top", file: file, line: line)
  }
}
