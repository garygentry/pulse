import XCTest
import PulseKit
import PulseMock

/// Settings manages several saved servers: switching the active one (from Settings and from the chrome's quick
/// switcher), renaming, removing after confirmation, starting the add flow, and the About section. Two mocks are
/// supplied by repeating the mock-server launch argument; the second is active after launch.
final class SettingsUITests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 180
  }

  /// Switches to the first server from Settings, then back to the second through the chrome's quick switcher.
  @MainActor
  func testSwitchActiveServerFromSettingsAndSwitcher() async throws {
    let (harness, app) = try await launchTwo()
    let first = harness.mocks[0].baseURL.mockPort, second = harness.mocks[1].baseURL.mockPort

    // From Settings.
    try app.sectionTab("settings").tap()
    let firstRow = try row(app, port: first)
    XCTAssertFalse(firstRow.isSelected, "the first server is active before switching")
    firstRow.tap()
    try await expectAttribute(firstRow, NSPredicate(format: "selected == true"), timeout: 15,
                              description: "be the active row")
    try app.sectionTab("overview").tap()
    try await expectHome(app, port: first)

    // From the chrome's quick switcher on a top-level screen.
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 5), "the chrome has no server button")
    chrome.tap()
    XCTAssertTrue(app.buttons[Identifiers.switcherDone].waitForExistence(timeout: 5), "the switcher did not open")
    try row(app, port: second).tap()
    XCTAssertTrue(app.buttons[Identifiers.switcherDone].waitForNonExistence(timeout: 15),
                  "the switcher did not close after switching")
    try await expectHome(app, port: second)

    // The server switched away from shows its last handshake, and the app does not contact it to show that.
    harness.clearRecordedRequests()
    try app.sectionTab("settings").tap()
    let away = try row(app, port: first)
    try await expectAttribute(away, NSPredicate(format: "label CONTAINS %@", "Compatible"), timeout: 10,
                              description: "read its last handshake")
    let active = try row(app, port: second)
    try await expectAttribute(active, NSPredicate(format: "label CONTAINS %@", StateText.live), timeout: 10,
                              description: "read the live state")

    // VoiceOver: each row reads nickname, address and status, and offers Rename and Remove as actions.
    for (element, port, status) in [(away, first, "Compatible"), (active, second, StateText.live)] {
      let label = element.label
      XCTAssertTrue(label.hasPrefix("127.0.0.1, "), "the row label does not start with the nickname: \(label)")
      XCTAssertTrue(label.contains("http://127.0.0.1:\(port)"), "the row label lacks the address: \(label)")
      XCTAssertTrue(label.contains(status), "the row label lacks '\(status)': \(label)")
      let actions = try XCTUnwrap(try element.accessibilityCustomActionNames(),
                                  "the row's accessibility custom actions could not be read")
      XCTAssertTrue(actions.contains("Rename"), "the row has no Rename action: \(actions)")
      XCTAssertTrue(actions.contains("Remove"), "the row has no Remove action: \(actions)")
    }
    let contacted = try await harness.mocks[0].recordedRequests()
    XCTAssertTrue(contacted.isEmpty, "the app contacted the non-active server: \(contacted.map(\.target))")
  }

  /// Twenty saved servers: the list scrolls to its last rows and a switch from there works.
  @MainActor
  func testTwentyServersScaleAndSwitch() async throws {
    let harness = try await MockHarness.start(self, count: 20)
    let ports = harness.mocks.map(\.baseURL.mockPort)
    let app = AppLauncher.launch(LaunchConfiguration(mockServers: harness.mocks.map(\.baseURL)))
    try await expectHome(app, port: ports[19], appearTimeout: 90)

    try app.sectionTab("settings").tap()
    let last = app.serverRows(port: ports[19]).firstMatch
    XCTAssertTrue(app.scrollTo(last, attempts: 12), "the list does not scroll to the last server")
    let target = app.serverRows(port: ports[18]).firstMatch
    XCTAssertTrue(app.scrollTo(target, attempts: 12), "the list does not scroll to the 19th server")
    XCTAssertFalse(target.isSelected, "the 19th server is active before switching")
    target.tap()
    try await expectAttribute(target, NSPredicate(format: "selected == true"), timeout: 15,
                              description: "be the active row")
    try app.sectionTab("overview").tap()
    try await expectHome(app, port: ports[18])
  }

  /// Right after a switch the home reads "not refreshed yet": it never shows the previous server's refresh time,
  /// and changes only with the new server's first tick.
  @MainActor
  func testHomeAfterSwitchIsNotRefreshedYet() async throws {
    let (harness, app) = try await launchTwo()
    let first = harness.mocks[0].baseURL.mockPort
    let refreshed = app.element(Identifiers.homeRefreshed)
    try await expectAttribute(refreshed, NSPredicate(format: "label BEGINSWITH %@", "Overview refreshed at"),
                              timeout: 15, description: "show the active server's refresh")

    // A starting server sends no tick until it is ready.
    try await harness.mocks[0].apply(.notReady)
    try app.sectionTab("settings").tap()
    let target = try row(app, port: first)
    target.tap()
    try await expectAttribute(target, NSPredicate(format: "selected == true"), timeout: 15,
                              description: "be the active row")
    try app.sectionTab("overview").tap()
    let address = app.element(Identifiers.homeAddress)
    try await expectAttribute(address, NSPredicate(format: "label CONTAINS %@", "127.0.0.1:\(first)"), timeout: 15,
                              description: "name port \(first)")
    try await expectLabel(refreshed, equals: "Overview not refreshed yet", timeout: 10)

    try await harness.mocks[0].apply(.normal)
    _ = try await harness.mocks[0].emitTick(changing: nil)
    try await expectAttribute(refreshed, NSPredicate(format: "label BEGINSWITH %@", "Overview refreshed at"),
                              timeout: 30, description: "refresh on the new server's first tick")
  }

  /// Diagnostics shows the required and server contracts, the capabilities, the state and a growing time in state;
  /// under an unhealthy server the cause is the server's message with no address; Retry returns to live.
  @MainActor
  func testDiagnosticsContentsRedactionAndRetry() async throws {
    let harness = try await MockHarness.start(self)
    let mock = harness.primary
    let app = AppLauncher.launch(LaunchConfiguration(mockServers: [mock.baseURL]))
    try await expectHome(app, port: mock.baseURL.mockPort)
    let homeCapabilities = app.element(Identifiers.homeCapabilities)
    XCTAssertTrue(homeCapabilities.exists, "the home has no capabilities row")
    let capabilities = rowValue(homeCapabilities.label)

    try openDiagnostics(app)
    XCTAssertTrue(app.element(Identifiers.diagnosticsRequiredContract).label.contains("1.0"),
                  "required contract: \(app.element(Identifiers.diagnosticsRequiredContract).label)")
    let serverContract = app.element(Identifiers.diagnosticsServerContract)
    XCTAssertTrue(serverContract.label.contains("1.1"), "server contract: \(serverContract.label)")
    XCTAssertEqual(rowValue(app.element(Identifiers.diagnosticsCapabilities).label), capabilities,
                   "Diagnostics and the home disagree on the capabilities")
    try await expectAttribute(app.element(Identifiers.diagnosticsState),
                              NSPredicate(format: "label CONTAINS %@", StateText.live), timeout: 10,
                              description: "show the live state")

    // Time in state grows: two reads at least 2 s apart.
    let duration = app.element(Identifiers.diagnosticsDuration)
    XCTAssertTrue(duration.waitForExistence(timeout: 5), "Diagnostics shows no time in state")
    let start = try XCTUnwrap(seconds(in: duration.label), "unreadable time in state: \(duration.label)")
    let grown = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
      (seconds(in: duration.label) ?? 0) >= start + 2
    }, object: nil)
    let result = await XCTWaiter().fulfillment(of: [grown], timeout: 8)
    XCTAssertEqual(result, .completed, "time in state stayed at \(duration.label) (from \(start) s)")

    // Unhealthy: the cause is the server's message, never an address.
    try app.sectionTab("overview").tap()
    try await mock.apply(.unhealthy)
    _ = try await mock.emitTick(changing: [.overview])
    try await expectLabel(app.element(Identifiers.homeState), equals: StateText.unhealthy, timeout: 10)
    try openDiagnostics(app)
    try await expectAttribute(app.element(Identifiers.diagnosticsState),
                              NSPredicate(format: "label CONTAINS %@", StateText.unhealthy), timeout: 10,
                              description: "show server unhealthy")
    let cause = app.element(Identifiers.diagnosticsErrorCause)
    XCTAssertTrue(app.scrollTo(cause), "Diagnostics shows no cause")
    XCTAssertTrue(cause.label.contains("Required estate model is missing"), "cause: \(cause.label)")
    for id in [Identifiers.diagnosticsErrorCause, Identifiers.diagnosticsStateDetail] {
      let text = app.element(id)
      XCTAssertFalse(text.exists && text.label.contains("127.0.0.1"), "\(id) shows the address: \(text.label)")
    }

    // Retry returns to live once the server is healthy again.
    try await mock.apply(.normal)
    let retry = app.buttons[Identifiers.diagnosticsRetry]
    XCTAssertTrue(app.scrollTo(retry), "Diagnostics has no Retry")
    // The store's own retry timer would also reach live within the wait below, so the tap itself must send a
    // handshake promptly: a new session request received after the tap, well inside the timer's period.
    let tappedAt = ContinuousClock.now
    retry.tap()
    var handshake: MockRequestRecord?
    let handshakeDeadline = tappedAt + .seconds(2)
    while handshake == nil, ContinuousClock.now < handshakeDeadline {
      handshake = try await mock.recordedRequests().first { $0.operation == .session && $0.receivedAt > tappedAt }
      if handshake == nil { try await Task.sleep(for: .milliseconds(50)) }
    }
    XCTAssertNotNil(handshake, "Retry sent no handshake within 2 s of the tap")
    let state = app.element(Identifiers.diagnosticsState)
    XCTAssertTrue(app.scrollTo(state) || state.exists, "Diagnostics lost its state row")
    try await expectAttribute(state, NSPredicate(format: "label CONTAINS %@", StateText.live), timeout: 20,
                              description: "return to live after Retry")
  }

  /// Renames a server from a prefilled sheet; the row and, once active, the home show the new nickname, and an
  /// empty rename restores the host.
  @MainActor
  func testRenameAndRestoreHost() async throws {
    let (harness, app) = try await launchTwo()
    let first = harness.mocks[0].baseURL.mockPort

    try app.sectionTab("settings").tap()
    try rename(app, port: first, to: "Lab bench", prefilled: "127.0.0.1")
    let renamed = try row(app, port: first)
    try await expectAttribute(renamed, NSPredicate(format: "label BEGINSWITH %@", "Lab bench,"), timeout: 10,
                              description: "show the new nickname")

    // Switching to it shows the nickname on the home.
    renamed.tap()
    try await expectAttribute(renamed, NSPredicate(format: "selected == true"), timeout: 15,
                              description: "be the active row")
    try app.sectionTab("overview").tap()
    try await expectHome(app, port: first)
    try await expectAttribute(app.element(Identifiers.homeNickname), NSPredicate(format: "label CONTAINS %@",
                              "Lab bench"), timeout: 10, description: "show the nickname")

    try app.sectionTab("settings").tap()
    try rename(app, port: first, to: "", prefilled: "Lab bench")
    try await expectAttribute(try row(app, port: first), NSPredicate(format: "label BEGINSWITH %@", "127.0.0.1,"),
                              timeout: 10, description: "show the host again")
  }

  /// Removing the active server asks first: Cancel keeps it; Remove deletes it and the most recently active
  /// remaining server becomes active. Removing the last server returns to onboarding.
  @MainActor
  func testRemoveActiveServerAfterConfirmation() async throws {
    let (harness, app) = try await launchTwo()
    let first = harness.mocks[0].baseURL.mockPort, second = harness.mocks[1].baseURL.mockPort

    try app.sectionTab("settings").tap()
    // The dialog names the server by nickname and address; Cancel keeps it.
    try requestRemoval(app, port: second)
    let message = app.staticTexts.matching(NSPredicate(
      format: "label CONTAINS %@ AND label CONTAINS %@", "127.0.0.1 (", "http://127.0.0.1:\(second))")).firstMatch
    XCTAssertTrue(message.waitForExistence(timeout: 5), "the dialog does not name the nickname and address")
    cancelDialog(app)
    XCTAssertTrue(try row(app, port: second).exists, "Cancel removed the server")
    XCTAssertEqual(app.allServerRows.count, 2)

    // Remove deletes it.
    try requestRemoval(app, port: second)
    try tapDialogButton(app, identifier: Identifiers.settingsRemoveConfirm, label: "Remove server")
    XCTAssertTrue(app.serverRows(port: second).firstMatch.waitForNonExistence(timeout: 15),
                  "the confirmed removal left the row")
    let remaining = try row(app, port: first)
    try await expectAttribute(remaining, NSPredicate(format: "selected == true"), timeout: 15,
                              description: "be the active row")
    XCTAssertEqual(app.allServerRows.count, 1)
    try app.sectionTab("overview").tap()
    try await expectHome(app, port: first)

    // Removing the last server returns to onboarding.
    try app.sectionTab("settings").tap()
    try requestRemoval(app, port: first)
    try tapDialogButton(app, identifier: Identifiers.settingsRemoveConfirm, label: "Remove server")
    XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 15),
                  "removing the last server did not return to onboarding")
    XCTAssertFalse(app.tabBars.firstMatch.exists, "onboarding still shows the tab bar")
  }

  /// "Add server" in Settings opens the same add flow; plain-HTTP addresses (loopback or public) are refused in
  /// manual entry, and Cancel closes the flow with the list unchanged.
  /// The About section shows the app version and the contract version the app speaks.
  @MainActor
  func testAddServerFromSettingsAndAbout() async throws {
    let (harness, app) = try await launchTwo()

    try app.sectionTab("settings").tap()
    let version = app.element(Identifiers.settingsAboutVersion)
    XCTAssertTrue(app.scrollTo(version), "Settings has no version row")
    XCTAssertTrue(version.label.range(of: #"\d+\.\d+"#, options: .regularExpression) != nil,
                  "the version row shows no version: \(version.label)")
    let contract = app.element(Identifiers.settingsAboutContract)
    XCTAssertTrue(contract.exists, "Settings has no contract row")
    XCTAssertTrue(contract.label.contains("Speaks contract 1."), "the contract row is '\(contract.label)'")

    let add = app.buttons[Identifiers.settingsServersAdd]
    for _ in 0..<8 where !(add.exists && add.isHittable) { app.swipeDown() }
    XCTAssertTrue(add.isHittable, "Settings has no Add server")
    add.tap()
    XCTAssertTrue(app.element(Identifiers.addServerRoot).waitForExistence(timeout: 5), "the add flow did not open")
    let enter = app.buttons[Identifiers.onboardingEnterAddress]
    XCTAssertTrue(enter.waitForExistence(timeout: 5), "the add flow offers no manual entry")
    enter.tap()
    let field = app.textFields[Identifiers.manualEntryField]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "manual entry has no address field")
    harness.clearRecordedRequests()
    let input = "http://127.0.0.1:\(harness.mocks[0].baseURL.mockPort)"
    field.tap()
    field.typeText(input)
    app.buttons[Identifiers.manualEntryContinue].tap()
    let message = app.element(Identifiers.rejection("address.notHTTPS"))
    XCTAssertTrue(message.waitForExistence(timeout: 5), "no plain-HTTP rejection for \(input)")
    XCTAssertFalse(app.element(Identifiers.confirmSheet).exists, "a refused entry went on to confirmation")

    // A public plain-HTTP address is refused the same way.
    field.tap()
    let typed = (field.value as? String) ?? ""
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: typed.count + 4))
    field.typeText("http://pulse.example.com")
    app.buttons[Identifiers.manualEntryContinue].tap()
    XCTAssertTrue(message.waitForExistence(timeout: 5), "no plain-HTTP rejection for http://pulse.example.com")
    XCTAssertFalse(app.element(Identifiers.confirmSheet).exists, "a refused entry went on to confirmation")

    // Cancel closes the flow and leaves the list unchanged.
    app.element(Identifiers.addServerRoot).navigationBars.buttons.element(boundBy: 0).tap()
    let cancel = app.buttons[Identifiers.addServerCancel]
    XCTAssertTrue(cancel.waitForExistence(timeout: 5), "the add flow has no Cancel")
    cancel.tap()
    XCTAssertTrue(app.element(Identifiers.addServerRoot).waitForNonExistence(timeout: 5), "the add flow stayed open")
    XCTAssertEqual(app.allServerRows.count, 2, "cancelling the add changed the server list")
    let recorded = try await harness.primary.recordedRequests()
    XCTAssertTrue(recorded.isEmpty, "a refused entry reached the mock: \(recorded.map(\.target))")
  }

  // MARK: Steps

  /// Starts two mocks, launches with both and waits until the second is live on the home.
  @MainActor
  private func launchTwo(file: StaticString = #filePath,
                         line: UInt = #line) async throws -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(self, count: 2)
    let app = AppLauncher.launch(LaunchConfiguration(mockServers: harness.mocks.map(\.baseURL)))
    try await expectHome(app, port: harness.mocks[1].baseURL.mockPort, file: file, line: line)
    return (harness, app)
  }

  /// Waits for the home to show the server on `port`, live.
  @MainActor
  private func expectHome(_ app: XCUIApplication, port: Int, appearTimeout: TimeInterval = 20,
                          file: StaticString = #filePath, line: UInt = #line) async throws {
    let address = app.element(Identifiers.homeAddress)
    XCTAssertTrue(address.waitForExistence(timeout: appearTimeout), "the home is not shown", file: file, line: line)
    try await expectAttribute(address, NSPredicate(format: "label CONTAINS %@", "127.0.0.1:\(port)"), timeout: 15,
                              description: "name port \(port)", file: file, line: line)
    try await expectLabel(app.element(Identifiers.homeState), equals: StateText.live, timeout: 15,
                          file: file, line: line)
  }

  /// The hittable row for `port` (the Settings list or the switcher, whichever is in front).
  @MainActor
  private func row(_ app: XCUIApplication, port: Int, file: StaticString = #filePath,
                   line: UInt = #line) throws -> XCUIElement {
    let query = app.serverRows(port: port)
    XCTAssertTrue(query.firstMatch.waitForExistence(timeout: 10), "no row for port \(port)", file: file, line: line)
    let hittable = query.allElementsBoundByIndex.first { $0.isHittable }
    return try XCTUnwrap(hittable ?? query.firstMatch, file: file, line: line)
  }

  /// Renames the server on `port` through the row's context menu, checking that the sheet opens with `prefilled`.
  @MainActor
  private func rename(_ app: XCUIApplication, port: Int, to name: String, prefilled: String,
                      file: StaticString = #filePath, line: UInt = #line) throws {
    try row(app, port: port, file: file, line: line).press(forDuration: 1.2)
    let menuItem = app.buttons["Rename"]
    XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "the row has no Rename menu item", file: file, line: line)
    menuItem.tap()
    let field = app.textFields[Identifiers.settingsRenameField]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "the rename sheet has no field", file: file, line: line)
    let current = (field.value as? String) ?? ""
    XCTAssertEqual(current, prefilled, "the rename sheet is not prefilled with the nickname", file: file, line: line)
    field.tap()
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 4))
    if !name.isEmpty { field.typeText(name) }
    app.buttons[Identifiers.settingsRenameSave].tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the rename sheet did not close", file: file, line: line)
  }

  /// Shows Diagnostics in the Settings tab (pushing it unless the tab still shows it).
  @MainActor
  private func openDiagnostics(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) throws {
    try app.sectionTab("settings", file: file, line: line).tap()
    let root = app.element(Identifiers.diagnosticsRoot)
    if !root.waitForExistence(timeout: 2) {
      let row = app.element(Identifiers.settingsDiagnosticsRow)
      XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row", file: file, line: line)
      row.tap()
    }
    XCTAssertTrue(app.element(Identifiers.diagnosticsRequiredContract).waitForExistence(timeout: 5),
                  "Diagnostics did not open", file: file, line: line)
  }

  /// Opens the removal confirmation for the server on `port` with the row's trailing swipe action.
  @MainActor
  private func requestRemoval(_ app: XCUIApplication, port: Int, file: StaticString = #filePath,
                              line: UInt = #line) throws {
    try row(app, port: port, file: file, line: line).swipeLeft()
    let remove = app.buttons.matching(NSPredicate(
      format: "identifier BEGINSWITH %@ OR label == %@", "settings.server.remove.", "Remove")).firstMatch
    XCTAssertTrue(remove.waitForExistence(timeout: 5), "the row has no Remove swipe action", file: file, line: line)
    remove.tap()
  }

  /// Taps a confirmation-dialog button. A system dialog may not expose the identifiers the app sets, so the button's
  /// label also matches.
  @MainActor
  private func tapDialogButton(_ app: XCUIApplication, identifier: String, label: String,
                               file: StaticString = #filePath, line: UInt = #line) throws {
    let button = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@", identifier, label))
      .firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5), "the dialog has no '\(label)'", file: file, line: line)
    button.tap()
    XCTAssertTrue(button.waitForNonExistence(timeout: 5), "the dialog did not close", file: file, line: line)
  }

  /// Cancels the confirmation dialog. When the system presents it as a popover it has no Cancel button and is
  /// cancelled by tapping outside it, the same as an operator would.
  @MainActor
  private func cancelDialog(_ app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
    let confirm = app.buttons[Identifiers.settingsRemoveConfirm]
    XCTAssertTrue(confirm.waitForExistence(timeout: 5), "no removal confirmation", file: file, line: line)
    let cancel = app.buttons.matching(NSPredicate(format: "identifier == %@ OR label == %@",
                                                  Identifiers.settingsRemoveCancel, "Cancel")).firstMatch
    if cancel.exists {
      cancel.tap()
    } else {
      let outside = app.otherElements["PopoverDismissRegion"]
      XCTAssertTrue(outside.exists, "the dialog offers no way to cancel", file: file, line: line)
      outside.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.6)).tap()
    }
    XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "the dialog did not close", file: file, line: line)
  }
}

/// The value part of a combined "<label>, <value>" row.
private func rowValue(_ label: String) -> String {
  guard let comma = label.range(of: ", ") else { return label }
  return String(label[comma.upperBound...])
}

/// The number of seconds in a formatted duration such as "1 min, 5 sec" or "1m 5s", or `nil` without a number.
private func seconds(in label: String) -> Int? {
  var total = 0, found = false
  for match in label.matches(of: /(\d+)\s*([A-Za-z]+)/) {
    guard let value = Int(match.1) else { continue }
    switch match.2.lowercased().first {
    case "h": total += value * 3600
    case "m": total += value * 60
    case "s": total += value
    default: continue
    }
    found = true
  }
  return found ? total : nil
}
