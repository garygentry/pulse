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
  }

  /// Renames a server; the row shows the new nickname, and an empty rename restores the host.
  @MainActor
  func testRenameAndRestoreHost() async throws {
    let (harness, app) = try await launchTwo()
    let first = harness.mocks[0].baseURL.mockPort

    try app.sectionTab("settings").tap()
    try rename(app, port: first, to: "Lab bench")
    let renamed = try row(app, port: first)
    try await expectAttribute(renamed, NSPredicate(format: "label BEGINSWITH %@", "Lab bench,"), timeout: 10,
                              description: "show the new nickname")

    try rename(app, port: first, to: "")
    try await expectAttribute(try row(app, port: first), NSPredicate(format: "label BEGINSWITH %@", "127.0.0.1,"),
                              timeout: 10, description: "show the host again")
  }

  /// Removing the active server asks first: Cancel keeps it; Remove deletes it and the most recently active
  /// remaining server becomes active.
  @MainActor
  func testRemoveActiveServerAfterConfirmation() async throws {
    let (harness, app) = try await launchTwo()
    let first = harness.mocks[0].baseURL.mockPort, second = harness.mocks[1].baseURL.mockPort

    try app.sectionTab("settings").tap()
    // Cancel keeps it.
    try requestRemoval(app, port: second)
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
  }

  /// "Add server" in Settings opens the same add flow; a loopback plain-HTTP address is refused in manual entry.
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
  private func expectHome(_ app: XCUIApplication, port: Int, file: StaticString = #filePath,
                          line: UInt = #line) async throws {
    let address = app.element(Identifiers.homeAddress)
    XCTAssertTrue(address.waitForExistence(timeout: 20), "the home is not shown", file: file, line: line)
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

  /// Renames the server on `port` through the row's context menu.
  @MainActor
  private func rename(_ app: XCUIApplication, port: Int, to name: String, file: StaticString = #filePath,
                      line: UInt = #line) throws {
    try row(app, port: port, file: file, line: line).press(forDuration: 1.2)
    let menuItem = app.buttons["Rename"]
    XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "the row has no Rename menu item", file: file, line: line)
    menuItem.tap()
    let field = app.textFields[Identifiers.settingsRenameField]
    XCTAssertTrue(field.waitForExistence(timeout: 5), "the rename sheet has no field", file: file, line: line)
    field.tap()
    let current = (field.value as? String) ?? ""
    field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count + 4))
    if !name.isEmpty { field.typeText(name) }
    app.buttons[Identifiers.settingsRenameSave].tap()
    XCTAssertTrue(field.waitForNonExistence(timeout: 5), "the rename sheet did not close", file: file, line: line)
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
