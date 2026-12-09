import Foundation
import XCTest
import PulseMock

/// Shared steps for the notification UI suites. Every wait is an element expectation, never a fixed sleep.
///
/// Springboard (banners, Notification Center, the permission alert and the icon badge) is reached only through this
/// file, so the iOS element shapes are fixed in one place.
@MainActor
enum NotificationsUI {
  // MARK: Placeholders

  /// The all-zero placeholder APNs token (64 hex characters). Public-safe.
  nonisolated static let placeholderAPNsToken = String(repeating: "0", count: 64)
  /// The placeholder pairing token from `connect-link/with-pair-token` (22 × "A").
  nonisolated static let placeholderPairToken = String(repeating: "A", count: 22)

  // MARK: Fixture titles

  /// The `aps.alert.title` of each push-payload fixture the suites inject (contract/fixtures/push-payload).
  nonisolated static let firingCriticalTitle = "ExampleHostDown"
  nonisolated static let firingWarningTitle = "ExampleDiskFull"
  nonisolated static let firingInfoTitle = "ExampleCertExpiring"
  nonisolated static let summaryMixedTitle = "12 alerts changed"
  /// The fingerprint `firing-critical` targets (`pulse.target.fingerprint`).
  nonisolated static let firingCriticalFingerprint = "0000000000000001"

  /// The Pulse app's name on the Home Screen.
  nonisolated static let appIconName = "Pulse"

  // MARK: Links

  /// The Debug pair link for the saved server at `index` (saved order equals the launch's mock order) with the
  /// placeholder pair token: `pulse://debug/pair?server=<index>&pair=<token>`. A connect link cannot name the
  /// loopback, plain-HTTP mock (link validation is the same in Debug and Release), so the Debug app hands this token
  /// straight to the pairing flow. Deliver it with `deliverPairLink(_:_:)`.
  nonisolated static func pairLink(serverIndex index: Int) -> String {
    "pulse://debug/pair?server=\(index)&pair=\(placeholderPairToken)"
  }

  /// The Debug pair link for `mock`, one of `harness.mocks` (the launch saves the mocks in that order).
  static func pairLink(for mock: any MockControlling, in harness: MockHarness,
                       file: StaticString = #filePath, line: UInt = #line) -> String {
    let index = harness.mocks.firstIndex { $0.baseURL == mock.baseURL }
    XCTAssertNotNil(index, "the mock is not one of the harness's mocks", file: file, line: line)
    return pairLink(serverIndex: index ?? 0)
  }

  /// Delivers a pair link (or any `pulse://` link) to the running app through the system and waits for the app to
  /// be foreground again. Never `XCUIApplication.open`, which relaunches the app.
  static func deliverPairLink(_ app: XCUIApplication, _ link: String,
                              file: StaticString = #filePath, line: UInt = #line) throws {
    let url = try XCTUnwrap(URL(string: link), file: file, line: line)
    XCUIDevice.shared.system.open(url)
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10),
                  "the app is not in the foreground after the link", file: file, line: line)
  }

  /// Delivers `pulse://debug/notify?scenario=<scenario>` to the running app through the system (the same mechanism
  /// as `MonitoringUI.deliver`, which only builds `pulse://open/` links), and waits for the app to be foreground
  /// again. Never `XCUIApplication.open`, which relaunches the app.
  static func deliverDebugNotify(_ app: XCUIApplication, scenario: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
    let url = try XCTUnwrap(URL(string: "pulse://debug/notify?scenario=\(scenario)"), file: file, line: line)
    XCUIDevice.shared.system.open(url)
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10),
                  "the app is not in the foreground after the debug notify link", file: file, line: line)
  }

  // MARK: Springboard

  /// Springboard.
  static var springboard: XCUIApplication { XCUIApplication(bundleIdentifier: "com.apple.springboard") }

  /// Taps "Allow" if Springboard's notification prompt is up within `timeout`; returns whether it was.
  @discardableResult
  static func allowIfPrompted(timeout: TimeInterval = 3) -> Bool {
    let allow = springboard.alerts.buttons["Allow"]
    guard allow.waitForExistence(timeout: timeout) else { return false }
    allow.tap()
    return true
  }

  /// The banner whose label contains `title`. On iOS 27 a banner is a `BannerNotification` element with identifier
  /// `NotificationShortLookView` and label "PULSE, now, <title>, <body>". Notification Center cells contain the same
  /// view, so query this while Notification Center is closed.
  static func banner(titled title: String) -> XCUIElement {
    springboard.descendants(matching: .any).matching(shortLook(title)).firstMatch
  }

  /// Opens Notification Center (if needed) and returns the cell whose label contains `title`, scrolled on screen
  /// when it is listed.
  static func notificationCenterCell(titled title: String) -> XCUIElement {
    openNotificationCenter()
    let cell = notificationCells(titled: title).firstMatch
    if cell.waitForExistence(timeout: 2) { reveal(cell) }
    return cell
  }

  /// Number of Notification Center cells whose label contains `title` (collapse replacement assertions). Opens
  /// Notification Center, counts, and closes it again.
  static func notificationCount(titled title: String) -> Int {
    openNotificationCenter()
    _ = notificationCells(titled: title).firstMatch.waitForExistence(timeout: 2)
    let count = notificationCells(titled: title).count
    closeNotificationCenter()
    return count
  }

  /// Terminates `app`, then taps the Notification Center cell for `title`, and returns the relaunched app.
  /// The launch must have used `stickyArguments = true`.
  static func coldLaunchByTapping(_ app: XCUIApplication, title: String,
                                  file: StaticString = #filePath, line: UInt = #line) -> XCUIApplication {
    app.terminate()
    XCTAssertTrue(app.wait(for: .notRunning, timeout: 10), "the app did not terminate", file: file, line: line)
    let cell = notificationCenterCell(titled: title)
    XCTAssertTrue(cell.waitForExistence(timeout: 10), "no Notification Center cell for \(title)",
                  file: file, line: line)
    XCTAssertTrue(tapCell(cell, opening: app, timeout: 20), "tapping the notification did not launch the app",
                  file: file, line: line)
    return app
  }

  /// Opens the notification behind a Notification Center `cell` and waits for `app` to come to the foreground;
  /// returns whether it did. Scrolls the cell on screen, drags its platter (`ShortLook.Platter.Content.Seamless`)
  /// 120 pt right and taps the revealed "Open" swipe action. On the iOS 27 simulator a plain tap on a Notification
  /// Center cell is logged by SpringBoard as the default action but never reaches the app (no launch, no response),
  /// while "Open" does, warm or cold. A fast `swipeRight()` often reveals nothing, hence the slow drag; tried twice.
  @discardableResult
  static func tapCell(_ cell: XCUIElement, opening app: XCUIApplication, timeout: TimeInterval = 10) -> Bool {
    for _ in 0..<2 {
      openNotificationCenter()
      reveal(cell)
      let platter = cell.descendants(matching: .button)["ShortLook.Platter.Content.Seamless"]
      let target = platter.exists ? platter : cell
      let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: target)
      _ = XCTWaiter().wait(for: [hittable], timeout: 3)
      guard target.exists else { break }
      let start = target.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.5))
      start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 120, dy: 0)),
                  withVelocity: 300, thenHoldForDuration: 0.1)
      let open = springboard.buttons.matching(identifier: "swipe-action-button-identifier")
        .matching(NSPredicate(format: "label == 'Open'")).firstMatch
      guard open.waitForExistence(timeout: 3) else { continue }
      open.tap()
      if app.wait(for: .runningForeground, timeout: timeout / 2) { return true }
    }
    return app.state == .runningForeground
  }

  /// Removes every delivered Pulse notification from Notification Center, then returns to `app` if it was foreground
  /// (a `setUp` may pass an app that is not running yet).
  ///
  /// Mechanism: opens Notification Center and, while a Pulse cell is listed, swipes the cell left and taps its
  /// "Clear" swipe action ("Clear All" on a stacked group). Notification Center persists across tests and launches,
  /// so suites call this first.
  static func clearDelivered(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let wasForeground = app.state == .runningForeground
    openNotificationCenter()
    let cells = pulseCells
    for _ in 0..<20 {
      let cell = cells.firstMatch
      guard cell.waitForExistence(timeout: 1) else { break }
      let before = cells.count
      reveal(cell)
      cell.swipeLeft()
      let clear = springboard.buttons.matching(clearAction).firstMatch
      guard clear.waitForExistence(timeout: 3) else { continue }
      clear.tap()
      let deadline = Date.now.addingTimeInterval(3)
      while cells.count >= before && Date.now < deadline { _ = cells.firstMatch.waitForNonExistence(timeout: 0.3) }
    }
    XCTAssertFalse(cells.firstMatch.exists, "Notification Center still lists a Pulse notification",
                   file: file, line: line)
    closeNotificationCenter()
    guard wasForeground else { return }
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app is not foreground after clearing",
                  file: file, line: line)
  }

  /// The number on the Pulse Home Screen icon badge, or `nil` when it shows none. Sends the app to the background
  /// (Home), reads the icon, and leaves Springboard showing; call `app.activate()` to return. On iOS 27 the icon's
  /// accessibility value reads "3 new items".
  static func iconBadge(file: StaticString = #filePath, line: UInt = #line) -> Int? {
    XCUIDevice.shared.press(.home)
    let icon = springboard.icons[appIconName]
    XCTAssertTrue(icon.waitForExistence(timeout: 10), "no \(appIconName) icon on the Home Screen",
                  file: file, line: line)
    return badgeValue(icon.value as? String)
  }

  /// Parses an icon's accessibility value (for example "3 new items" or "3") into its leading number; `nil` for no
  /// value or no number.
  nonisolated static func badgeValue(_ value: String?) -> Int? {
    guard let value else { return nil }
    let digits = value.drop { !$0.isNumber }.prefix { $0.isNumber }
    return Int(digits)
  }

  // MARK: Notification Center

  /// Notification Center cells for a Pulse notification whose label contains `title`. On iOS 27 a cell has identifier
  /// `ListCell` and label "PULSE, now, <title>, <body>": a button for a single notification, a scroll view labelled
  /// "PULSE, Grouped, now, …" once Notification Center groups the app's notifications. Match any element type.
  static func notificationCells(titled title: String) -> XCUIElementQuery {
    springboard.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH[c] %@ AND label CONTAINS %@",
                                             "ListCell", "\(appIconName),", title))
  }

  /// Every Notification Center cell of a Pulse notification.
  static var pulseCells: XCUIElementQuery {
    springboard.descendants(matching: .any).matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH[c] %@",
                                             "ListCell", "\(appIconName),"))
  }

  /// Whether Notification Center is showing: its list view, `combined-list-view`, is in the hierarchy and on screen
  /// (it can stay loaded off screen after Notification Center closes).
  static var isNotificationCenterOpen: Bool {
    let list = springboard.descendants(matching: .any)["combined-list-view"]
    guard list.exists else { return false }
    let frame = list.frame
    return !frame.isEmpty && abs(frame.minY) < 1
  }

  /// Scrolls Notification Center until `cell` is on screen. Older notifications are listed below the screen edge
  /// (frame origin at the screen height) until the list is swiped up.
  static func reveal(_ cell: XCUIElement) {
    let list = springboard.descendants(matching: .any)["combined-list-view"]
    for _ in 0..<4 where cell.exists && !cell.isHittable && list.exists {
      list.swipeUp()
    }
  }

  /// Opens Notification Center by swiping down from the top-left edge, unless it is already open.
  static func openNotificationCenter() {
    if isNotificationCenterOpen { return }
    let top = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.01))
    top.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.6)))
    let deadline = Date.now.addingTimeInterval(5)
    while !isNotificationCenterOpen && Date.now < deadline {
      _ = springboard.descendants(matching: .any)["combined-list-view"].waitForExistence(timeout: 0.5)
    }
  }

  /// Closes Notification Center by swiping up from the bottom edge, if it is open (the same swipe over an app would
  /// send it Home).
  static func closeNotificationCenter() {
    guard isNotificationCenterOpen else { return }
    let bottom = springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99))
    bottom.press(forDuration: 0.1, thenDragTo: springboard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)))
    let deadline = Date.now.addingTimeInterval(5)
    while isNotificationCenterOpen && Date.now < deadline {
      _ = springboard.descendants(matching: .any)["combined-list-view"].waitForNonExistence(timeout: 0.5)
    }
  }

  private nonisolated static func shortLook(_ title: String) -> NSPredicate {
    NSPredicate(format: "identifier == %@ AND label CONTAINS %@", "NotificationShortLookView", title)
  }

  /// A cell's "Clear" (or a stack's "Clear All") swipe action.
  private nonisolated static var clearAction: NSPredicate {
    NSPredicate(format: "identifier == %@ AND label BEGINSWITH[c] %@", "swipe-action-button-identifier", "Clear")
  }
}
