import Foundation
import XCTest
import PulseKit
import PulseMock

/// Launches and navigation for the Settings-side notification states, shared by the accessibility audits and the
/// screenshots. Each state is one launch against push-capable mocks (unless the state needs the capability off),
/// seeded through `-PulseDebugSeedPushStatus` with the placeholder APNs token and granted permission unless stated.
/// The notification sheets (`Sheet`: pairing confirmations, guidance and results, and the payload-only sheet) are
/// opened the same way, through the Debug pair link or a tapped notification. Every wait is an element expectation,
/// never a fixed sleep.
@MainActor
enum NotificationsScreens {
  /// A Settings-side notification state.
  enum State: String, CaseIterable {
    /// Paired (seeded `on`); Settings scrolled to the Notifications header.
    case on
    /// Push capability, no pairing; Settings scrolled to the Notifications header.
    case off
    /// Paired, with every alert setting off in iOS (`alertsOff`); the Settings tab carries the attention phrase.
    case needsPermission
    /// Seeded `settingUp` with the first registration held by the mock.
    case settingUp
    /// Seeded `preferencesPendingSync`, any refresh held so the pending state stays.
    case preferencesPendingSync
    /// Seeded `refreshOverdue`, the activation refresh failing with a server error so it stays overdue.
    case refreshOverdue
    /// Seeded `unavailableOnServer` against a mock without the push capability.
    case unavailableOnServer
    /// Seeded `removedByServer` (no pairing, the removed notice pending).
    case removedByServer
    /// Seeded `registrationFailed`, the retry failing with a server error.
    case registrationFailed
    /// A move away from an unreachable server: the old-server warning row in Settings.
    case warning
    /// A refresh answered 401 while foreground: the removed notice banner up (Overview).
    case removedNotice
    /// Paired; Settings › Diagnostics scrolled to the Notifications group.
    case diagnostics
    /// Paired, with only Time Sensitive off in iOS (`timeSensitiveOff`): On, with the Time Sensitive note.
    case timeSensitiveNote

    /// The status key (`NotificationStatus.identifierKey`) the Settings section shows, for the status states.
    var statusKey: String? {
      switch self {
      case .on, .warning, .timeSensitiveNote: "on"
      case .off: "off"
      case .needsPermission, .settingUp, .preferencesPendingSync, .refreshOverdue, .unavailableOnServer,
           .removedByServer, .registrationFailed: rawValue
      case .removedNotice, .diagnostics: nil
      }
    }
  }

  /// The six seeded problem and transitional statuses audited in one loop.
  static let seededStatuses: [State] = [
    .preferencesPendingSync, .refreshOverdue, .unavailableOnServer, .removedByServer, .registrationFailed, .settingUp,
  ]

  /// The English label each status starts with (the combined status group reads it first).
  nonisolated static func statusLabel(_ key: String) -> String {
    switch key {
    case "on": "On"
    case "off": "Off"
    case "needsPermission": "Needs permission"
    case "settingUp": "Setting up"
    case "preferencesPendingSync": "Preferences pending sync"
    case "refreshOverdue": "Refresh overdue"
    case "unavailableOnServer": "Unavailable on this server"
    case "removedByServer": "Removed by the server"
    case "registrationFailed": "Registration failed"
    default: key
    }
  }

  /// The VoiceOver value of the Settings tab while a notification problem needs attention.
  nonisolated static let attentionPhrase = "Notifications need attention"

  /// How far down from the top of the screen the shell chrome reaches when expanded, measured by the last `open` on
  /// the Overview. The chrome scrolls with the list and leaves the hierarchy once collapsed, but the accessibility
  /// audit scrolls the list back up as it goes, so the audit needs this to know what the chrome can cover.
  private(set) static var chromeHeight: CGFloat?

  /// Launches `state` at `contentSize` for `testCase` and brings its screen to the front. Returns the app and the
  /// harness.
  static func open(_ state: State, in testCase: XCTestCase, contentSize: LaunchConfiguration.ContentSize,
                   file: StaticString = #filePath, line: UInt = #line) async throws -> (XCUIApplication, MockHarness) {
    let harness = try await MockHarness.start(
      testCase, count: state == .warning ? 2 : 1,
      configuration: .init(pushCapability: state != .unavailableOnServer))
    clearPushState(after: testCase, using: harness)
    switch state {
    case .settingUp, .preferencesPendingSync:
      try await harness.select(scenario: "timeout", for: .deviceRegister)
    case .refreshOverdue, .registrationFailed, .removedNotice:
      try await harness.select(scenario: "server-error", for: .deviceRegister)
    default:
      break
    }
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.contentSize = contentSize
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      switch state {
      case .needsPermission: config.stubNotificationPermission = "alertsOff"
      case .timeSensitiveNote: config.stubNotificationPermission = "timeSensitiveOff"
      default: config.stubNotificationPermission = "granted"
      }
      switch state {
      case .off: config.seedPushStatus = "off"
      case .needsPermission, .warning, .diagnostics, .on, .timeSensitiveNote: config.seedPushStatus = "on"
      case .removedNotice: config.seedPushStatus = "refreshOverdue"
      default: config.seedPushStatus = state.rawValue
      }
    }, file: file, line: line)
    // The launch waits for the live chrome, so it is on screen and fully expanded here.
    let chrome = app.descendants(matching: .any)[Identifiers.chromeServer].firstMatch
    chromeHeight = chrome.exists ? chrome.frame.maxY : nil

    switch state {
    case .warning:
      try await moveFromUnreachable(app, harness: harness, file: file, line: line)
      try settingsNotifications(app, file: file, line: line)
      MonitoringUI.reveal(app, warningRow(app), named: "warning row", file: file, line: line)
    case .removedNotice:
      try await revokeOnRefresh(app, harness: harness, file: file, line: line)
    case .diagnostics:
      try diagnosticsNotifications(app, file: file, line: line)
    case .needsPermission:
      expectSettingsAttention(app, file: file, line: line)
      try settingsNotifications(app, file: file, line: line)
      expectStatus(app, "needsPermission", file: file, line: line)
    default:
      try settingsNotifications(app, file: file, line: line)
      if let key = state.statusKey { expectStatus(app, key, file: file, line: line) }
    }
    return (app, harness)
  }

  // MARK: Sheets

  /// A pairing sheet step or a payload-only sheet, reached through the Debug pair link or a tapped notification.
  enum Sheet: String, CaseIterable {
    /// Push off; a pair link for the server: the enable confirmation.
    case enable
    /// Push on for `mocks[0]`; a pair link for `mocks[1]`: the move confirmation.
    case move
    /// Push on; a pair link for the push server: the re-pair confirmation.
    case repair
    /// Permission denied (stub); a pair link, then Confirm: the permission guidance.
    case permissionGuidance
    /// The redeem held past the client's write timeout (`timeout`): the timed-out result.
    case resultTimedOut
    /// The pair link for `mocks[0]` arrives during a short start delay, and the server is removed in Settings
    /// before start-up finishes: the flow finds the server gone and shows the server-removed result.
    case resultServerRemoved
    /// The pair link arrives during a 30 s start delay, so start-up does not finish within the readiness bound.
    case resultNotReady
    /// The redeem succeeds and the first registration fails with a server error.
    case resultNotRegistered
    /// A move from `mocks[0]` (unreachable) to `mocks[1]`: the redeemed result with the old-server warning.
    case resultOldServerWarning
    /// Push on, the push server unreachable, a firing alert tapped: payload-only "Server unreachable".
    case payloadOnlyUnreachable
    /// Push turned off, then a firing alert tapped: payload-only "No longer connected".
    case payloadOnlyNoLongerConnected

    /// The sheet's root identifier, asserted before the screen is used.
    var rootIdentifier: String {
      switch self {
      case .enable: Identifiers.pairingEnable
      case .move: Identifiers.pairingMove
      case .repair: Identifiers.pairingRepair
      case .permissionGuidance: Identifiers.pairingPermission
      case .resultTimedOut: Identifiers.pairingResult("timedOut")
      case .resultServerRemoved: Identifiers.pairingResult("serverRemoved")
      case .resultNotReady: Identifiers.pairingResult("notReady")
      case .resultNotRegistered: Identifiers.pairingResult("redeemedNotRegistered")
      case .resultOldServerWarning: Identifiers.pairingResult("redeemed")
      case .payloadOnlyUnreachable: Identifiers.payloadOnlyLabelUnreachable
      case .payloadOnlyNoLongerConnected: Identifiers.payloadOnlyLabelNoLongerConnected
      }
    }

    fileprivate var mockCount: Int {
      switch self {
      case .move, .resultServerRemoved, .resultOldServerWarning: 2
      default: 1
      }
    }

    fileprivate var seed: String {
      switch self {
      case .move, .repair, .resultOldServerWarning, .payloadOnlyUnreachable, .payloadOnlyNoLongerConnected: "on"
      default: "off"
      }
    }

    /// The Debug start delay: long enough to remove a server before start-up finishes, or (not ready) past the
    /// pairing flow's 10 s readiness bound.
    fileprivate var startDelayMs: Int? {
      switch self {
      case .resultServerRemoved: serverRemovedStartDelayMs
      case .resultNotReady: 30000
      default: nil
      }
    }
  }

  /// The start delay for the server-removed result. The pair link and the removal must both land before start-up
  /// finishes, and start-up must finish within the 10 s readiness bound after the link.
  nonisolated static let serverRemovedStartDelayMs = 13000

  /// Launches for `sheet` at `contentSize` and brings the sheet to the front. Returns the app and the harness.
  static func open(_ sheet: Sheet, in testCase: XCTestCase, contentSize: LaunchConfiguration.ContentSize,
                   file: StaticString = #filePath, line: UInt = #line) async throws -> (XCUIApplication, MockHarness) {
    let harness = try await MockHarness.start(testCase, count: sheet.mockCount,
                                              configuration: .init(pushCapability: true))
    clearPushState(after: testCase, using: harness)
    switch sheet {
    case .resultTimedOut: try await harness.select(scenario: "timeout", for: .pairingRedeem)
    case .resultNotRegistered: try await harness.select(scenario: "server-error", for: .deviceRegister)
    default: break
    }
    let app = try await MonitoringUI.launchLive(harness, configure: { config in
      config.contentSize = contentSize
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = sheet == .permissionGuidance ? "denied" : "granted"
      config.seedPushStatus = sheet.seed
      config.delayNotificationsStartMs = sheet.startDelayMs
    }, file: file, line: line)
    let root = app.element(sheet.rootIdentifier)

    switch sheet {
    case .enable, .repair, .resultNotReady:
      try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: harness.primary, in: harness),
                                          file: file, line: line)
    case .move:
      try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: harness.mocks[1], in: harness),
                                          file: file, line: line)
    case .permissionGuidance, .resultTimedOut, .resultNotRegistered:
      try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: harness.primary, in: harness),
                                          file: file, line: line)
      tapSheetButton(app, Identifiers.pairingConfirm, after: Identifiers.pairingEnable, file: file, line: line)
    case .resultServerRemoved:
      // The flow waits for start-up before it shows anything, so Settings is still reachable: remove the server the
      // link named (not the active one) before the delay ends. Settings is opened and the row brought on screen
      // first, so only the removal itself runs between the link and start-up.
      let target = harness.mocks[0]
      try app.sectionTab("settings", file: file, line: line).tap()
      let row = MonitoringUI.reveal(app, app.serverRows(port: target.baseURL.mockPort).firstMatch,
                                    named: "server row", file: file, line: line)
      try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: target, in: harness),
                                          file: file, line: line)
      removeServer(row, in: app, file: file, line: line)
      XCTAssertFalse(app.element(Identifiers.pairingEnable).exists,
                     "start-up finished before the removal: raise serverRemovedStartDelayMs", file: file, line: line)
    case .resultOldServerWarning:
      try await harness.mocks[0].apply(.unreachable)
      try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: harness.mocks[1], in: harness),
                                          file: file, line: line)
      tapSheetButton(app, Identifiers.pairingConfirm, after: Identifiers.pairingMove, file: file, line: line)
    case .payloadOnlyUnreachable:
      try await harness.primary.apply(.unreachable)
      try await expectAttribute(app.element(Identifiers.chromeServer),
                                NSPredicate(format: "NOT (label ENDSWITH %@)", ". \(StateText.live)."),
                                timeout: 40, description: "leave the live state", file: file, line: line)
      try tapFiringAlert(app, file: file, line: line)
    case .payloadOnlyNoLongerConnected:
      try settingsNotifications(app, file: file, line: line)
      MonitoringUI.reveal(app, Identifiers.notificationsTurnOff, file: file, line: line).tap()
      let confirm = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                     Identifiers.notificationsTurnOffConfirm, "Turn Off")).firstMatch
      XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the turn-off dialog has no Turn Off",
                    file: file, line: line)
      confirm.tap()
      let turnedOff = try await harness.waitForPush(.deviceRemove, timeout: 10)
      XCTAssertNotNil(turnedOff, "turning off sent no DELETE", file: file, line: line)
      // At AX5 Turn Off sits far below the status row, which the list unloads once scrolled away: scroll back up.
      for _ in 0..<10 where !status(app, "off").exists { app.swipeDown() }
      expectStatus(app, "off", file: file, line: line)
      try tapFiringAlert(app, file: file, line: line)
    }

    // The timed-out result waits for the client's 10 s write timeout; the not-ready one for the 10 s readiness bound.
    XCTAssertTrue(root.waitForExistence(timeout: 30),
                  "\(sheet.rootIdentifier) is not shown; on screen: \(sheetIdentifiers(app))", file: file, line: line)
    if sheet == .resultOldServerWarning {
      XCTAssertTrue(app.element(Identifiers.pairingResultOldServer).waitForExistence(timeout: 5),
                    "the result has no old-server warning", file: file, line: line)
    }
    if contentSize != .ax5 {
      let container = sheet.rootIdentifier.hasPrefix("payloadOnly") ? "payloadOnly.sheet" : "pairing.sheet"
      expandToLargeDetent(app, sheet: app.element(container), file: file, line: line)
    }
    return (app, harness)
  }

  /// Below accessibility sizes the pairing and payload-only sheets open at the medium detent, which the system draws
  /// as translucent glass over the screen behind: the audit then reads the blurred text behind the sheet as
  /// element-less text and samples the glass, not the text's backdrop, for contrast. Dragging the grabber up to the
  /// large detent gives the sheet its opaque background, the same one it has at accessibility sizes.
  static func expandToLargeDetent(_ app: XCUIApplication, sheet: XCUIElement,
                                          file: StaticString, line: UInt) {
    XCTAssertTrue(sheet.waitForExistence(timeout: 5), "no sheet container", file: file, line: line)
    let window = app.windows.firstMatch
    let top = sheet.frame.minY
    guard top > window.frame.height / 3 else { return }
    let start = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.frame.midX, dy: top + 6))
    let end = window.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: window.frame.midX, dy: 60))
    start.press(forDuration: 0.1, thenDragTo: end)
    let expanded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in sheet.frame.minY < window.frame.height / 3 },
                                              object: nil)
    XCTAssertEqual(XCTWaiter().wait(for: [expanded], timeout: 5), .completed,
                   "the sheet did not reach the large detent", file: file, line: line)
  }

  /// Waits for `screen` (a pairing step), then taps the sheet button `identifier`.
  private static func tapSheetButton(_ app: XCUIApplication, _ identifier: String, after screen: String,
                                     file: StaticString, line: UInt) {
    XCTAssertTrue(app.element(screen).waitForExistence(timeout: 15), "\(screen) is not shown", file: file, line: line)
    let button = app.buttons[identifier]
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no \(identifier) button", file: file, line: line)
    button.tap()
  }

  /// Posts firing-critical through the Debug injector (answering Springboard's prompt if it asks) and taps its
  /// banner.
  private static func tapFiringAlert(_ app: XCUIApplication, file: StaticString, line: UInt) throws {
    try NotificationsUI.deliverDebugNotify(app, scenario: "firing-critical", file: file, line: line)
    NotificationsUI.allowIfPrompted(timeout: 3)
    let banner = NotificationsUI.banner(titled: NotificationsUI.firingCriticalTitle)
    XCTAssertTrue(banner.waitForExistence(timeout: 10), "no banner for firing-critical", file: file, line: line)
    banner.tap()
  }

  /// Removes the saved server of `row`, its Settings row on screen, through the Remove swipe action and the
  /// confirmation.
  private static func removeServer(_ row: XCUIElement, in app: XCUIApplication, file: StaticString, line: UInt) {
    row.swipeLeft()
    let remove = app.buttons.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ OR label == %@", "settings.server.remove.", "Remove")).firstMatch
    XCTAssertTrue(remove.waitForExistence(timeout: 5), "the row has no Remove swipe action", file: file, line: line)
    remove.tap()
    let confirm = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                   Identifiers.settingsRemoveConfirm, "Remove server")).firstMatch
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no removal confirmation", file: file, line: line)
    confirm.tap()
    XCTAssertTrue(row.waitForNonExistence(timeout: 15), "the server row is still listed", file: file, line: line)
  }

  /// The pairing and payload-only identifiers on screen, for failure messages.
  private static func sheetIdentifiers(_ app: XCUIApplication) -> [String] {
    app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@ OR identifier BEGINSWITH %@", "pairing.", "payloadOnly."))
      .allElementsBoundByIndex.map(\.identifier)
  }

  // MARK: Clean-up

  /// The test case whose push state is already cleared at its end.
  private static var clearingTestCase: ObjectIdentifier?

  /// Clears the push state when `testCase` ends, pass or fail: the debug state reset leaves push records and pending
  /// notices in place, so a removed notice or old-server warning would otherwise show over every later test's
  /// screens. Restores every mock to normal, then relaunches seeded `off` against `harness`'s mock (the seed needs a
  /// server), which empties them.
  /// Registered once per test case; teardown blocks run last-registered first, so it runs before the harness stops.
  static func clearPushState(after testCase: XCTestCase, using harness: MockHarness) {
    guard clearingTestCase != ObjectIdentifier(testCase) else { return }
    clearingTestCase = ObjectIdentifier(testCase)
    testCase.addTeardownBlock { @MainActor in
      // A case that left a mock unreachable would otherwise fail the relaunch's wait for live.
      for mock in harness.mocks { try await mock.apply(.normal) }
      let app = try await MonitoringUI.launchLive(harness, configure: { $0.seedPushStatus = "off" })
      app.terminate()
    }
  }

  // MARK: Navigation

  /// Shows Settings and scrolls to the Notifications section header.
  static func settingsNotifications(_ app: XCUIApplication, file: StaticString = #filePath,
                                    line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown",
                  file: file, line: line)
    MonitoringUI.reveal(app, Identifiers.notificationsHeader, file: file, line: line)
  }

  /// Shows Settings › Diagnostics and scrolls to the Notifications group.
  static func diagnosticsNotifications(_ app: XCUIApplication, file: StaticString = #filePath,
                                       line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    let row = app.element(Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row", file: file, line: line)
    row.tap()
    XCTAssertTrue(app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 5), "Diagnostics is not shown",
                  file: file, line: line)
    MonitoringUI.reveal(app, Identifiers.diagnosticsNotifications, file: file, line: line)
  }

  /// The first old-server warning row in Settings (`notifications.warning.<uuid>`, not its Dismiss).
  static func warningRow(_ app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND NOT (identifier ENDSWITH %@)",
      Identifiers.notificationsWarningPrefix, ".dismiss")).firstMatch
  }

  /// The Settings status for `key`: the label's own identifier, or the combined status group reading its label first.
  static func status(_ app: XCUIApplication, _ key: String) -> XCUIElement {
    app.descendants(matching: .any).matching(NSPredicate(
      format: "identifier == %@ OR (identifier == %@ AND label BEGINSWITH %@)",
      Identifiers.notificationsStatus(key), Identifiers.notificationsStatus, statusLabel(key))).firstMatch
  }

  /// Waits for the Settings status to be `key`.
  static func expectStatus(_ app: XCUIApplication, _ key: String, timeout: TimeInterval = 15,
                           file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertTrue(status(app, key).waitForExistence(timeout: timeout),
                  "the status is not \(key): \(app.element(Identifiers.notificationsStatus).label)",
                  file: file, line: line)
  }

  /// Waits for the Settings tab's value to carry the attention phrase.
  static func expectSettingsAttention(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    guard let tab = try? app.sectionTab("settings", file: file, line: line) else { return }
    MonitoringUI.expectMatch(tab, NSPredicate(format: "value CONTAINS %@", attentionPhrase), timeout: 15,
                             file: file, line: line)
  }

  /// Scrolls the frontmost list down from where it is and asserts `items` come into view in the given order: each
  /// is first seen (hittable) no earlier than the one before it, and whenever several are on screen together their
  /// frames are in that order too. Lists unload rows that scroll away, so the order is checked step by step.
  static func assertScrollOrder(_ app: XCUIApplication, _ items: [(name: String, element: XCUIElement)],
                                swipes: Int = 12, file: StaticString = #filePath, line: UInt = #line) {
    var firstSeen = [Int?](repeating: nil, count: items.count)
    for step in 0...swipes {
      let visible = items.indices.filter { items[$0].element.exists && items[$0].element.isHittable }
      for index in visible where firstSeen[index] == nil { firstSeen[index] = step }
      for (above, below) in zip(visible, visible.dropFirst()) {
        XCTAssertLessThan(items[above].element.frame.midY, items[below].element.frame.midY,
                          "\(items[above].name) is not above \(items[below].name)", file: file, line: line)
      }
      if firstSeen.allSatisfy({ $0 != nil }) || step == swipes { break }
      app.swipeUp()
    }
    for (index, seen) in firstSeen.enumerated() {
      XCTAssertNotNil(seen, "\(items[index].name) never came into view", file: file, line: line)
    }
    let steps = firstSeen.compactMap { $0 }
    let seenAt = zip(items, firstSeen).map { item, step in "\(item.name)@\(step.map { String($0) } ?? "-")" }
    XCTAssertEqual(steps, steps.sorted(), "out of scroll order: \(seenAt.joined(separator: ", "))",
                   file: file, line: line)
  }

  /// Sends the app Home, waits until it leaves the foreground, and activates it again.
  static func backgroundAndActivate(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    XCUIDevice.shared.press(.home)
    let deadline = Date.now.addingTimeInterval(10)
    while app.state == .runningForeground && Date.now < deadline {
      _ = app.wait(for: .runningBackground, timeout: 0.5)
    }
    app.activate()
    XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10), "the app did not return to the foreground",
                  file: file, line: line)
  }

  // MARK: Flows

  /// Moves push from `mocks[0]` (made unreachable) to `mocks[1]` through the Debug pair link and closes the result.
  static func moveFromUnreachable(_ app: XCUIApplication, harness: MockHarness, file: StaticString = #filePath,
                                  line: UInt = #line) async throws {
    let (a, b) = (harness.mocks[0], harness.mocks[1])
    try await a.apply(.unreachable)
    try NotificationsUI.deliverPairLink(app, NotificationsUI.pairLink(for: b, in: harness), file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.pairingMove).waitForExistence(timeout: 15), "no move confirmation",
                  file: file, line: line)
    let confirm = app.buttons[Identifiers.pairingConfirm]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "the confirmation has no Confirm", file: file, line: line)
    confirm.tap()
    XCTAssertTrue(app.element(Identifiers.pairingResultOldServer).waitForExistence(timeout: 30),
                  "the result has no old-server warning", file: file, line: line)
    let done = app.buttons[Identifiers.pairingResultDone]
    XCTAssertTrue(done.waitForExistence(timeout: 5), "the result has no Done", file: file, line: line)
    done.tap()
    XCTAssertTrue(app.element(Identifiers.pairingSheet).waitForNonExistence(timeout: 10),
                  "the pairing sheet did not close", file: file, line: line)
    // The move also posts the warning as a banner over the Overview.
    XCTAssertTrue(app.element(Identifiers.noticeBanner(tone: "warn")).waitForExistence(timeout: 10),
                  "the move posted no warning banner", file: file, line: line)
  }

  /// With the launch refresh failed (seeded `refreshOverdue`, `server-error`), turns revocation on and activates the
  /// app again, so the retry is answered 401 and the removed notice shows over the Overview.
  static func revokeOnRefresh(_ app: XCUIApplication, harness: MockHarness, file: StaticString = #filePath,
                              line: UInt = #line) async throws {
    let failed = try await harness.waitForPush(.deviceRegister, status: 500, timeout: 15)
    XCTAssertNotNil(failed, "the launch refresh did not reach the mock", file: file, line: line)
    try await harness.setDeviceRevoked(true)
    harness.clearRecordedRequests()
    backgroundAndActivate(app, file: file, line: line)
    let revoked = try await harness.waitForPush(.deviceRegister, status: 401, timeout: 15)
    XCTAssertNotNil(revoked, "the activation did not retry the registration", file: file, line: line)
    XCTAssertTrue(app.element(Identifiers.noticeBanner(tone: "danger")).waitForExistence(timeout: 10),
                  "no removed notice after the 401", file: file, line: line)
  }
}
