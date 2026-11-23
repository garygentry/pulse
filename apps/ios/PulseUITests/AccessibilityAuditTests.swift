import XCTest
import PulseKit
import PulseMock

/// Runs the system accessibility audit on every screen of the app — onboarding, the Overview, Alerts Firing, Estate
/// Inventory, Timeline, Settings and Diagnostics — at the default text size and at the largest accessibility text
/// size (AX5), each screen in a fresh launch. Manual entry, the confirm sheet, the server switcher and a connection
/// banner are audited at AX5.
/// The dark-appearance tests audit the same screens again in dark, walking the shell's screens in one launch per size.
///
/// The text size is pinned by launch argument, so the audit's Dynamic Type probe (which changes the system size) is
/// skipped. At the default size its clipping check is skipped too: it predicts clipping at larger sizes, and the AX5
/// audit checks the largest size directly, clipping included.
final class AccessibilityAuditTests: XCTestCase {
  private var appearanceBefore: XCUIDevice.Appearance?

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  override func tearDown() {
    if let appearanceBefore { XCUIDevice.shared.appearance = appearanceBefore }
    appearanceBefore = nil
  }

  // MARK: Default size

  @MainActor func testOnboardingAtDefaultSize() async throws { try await audit(.onboarding, at: .standard) }
  @MainActor func testOverviewAtDefaultSize() async throws { try await audit(.overview, at: .standard) }
  @MainActor func testAlertsFiringAtDefaultSize() async throws { try await audit(.alertsFiring, at: .standard) }
  @MainActor func testEstateInventoryAtDefaultSize() async throws {
    try await audit(.estateInventory, at: .standard)
  }
  @MainActor func testTimelineAtDefaultSize() async throws { try await audit(.timeline, at: .standard) }
  @MainActor func testSettingsAtDefaultSize() async throws { try await audit(.settings, at: .standard) }
  @MainActor func testDiagnosticsAtDefaultSize() async throws { try await audit(.diagnostics, at: .standard) }

  // MARK: AX5

  @MainActor func testOnboardingAtAX5() async throws { try await audit(.onboarding, at: .ax5) }
  @MainActor func testManualEntryAtAX5() async throws { try await audit(.manualEntry, at: .ax5) }
  @MainActor func testConfirmSheetAtAX5() async throws { try await audit(.confirmSheet, at: .ax5) }
  @MainActor func testOverviewAtAX5() async throws { try await audit(.overview, at: .ax5) }
  @MainActor func testSwitcherAtAX5() async throws { try await audit(.switcher, at: .ax5) }
  @MainActor func testBannerAtAX5() async throws { try await audit(.banner, at: .ax5) }
  @MainActor func testAlertsFiringAtAX5() async throws { try await audit(.alertsFiring, at: .ax5) }
  @MainActor func testEstateInventoryAtAX5() async throws { try await audit(.estateInventory, at: .ax5) }
  @MainActor func testTimelineAtAX5() async throws { try await audit(.timeline, at: .ax5) }
  @MainActor func testSettingsAtAX5() async throws { try await audit(.settings, at: .ax5) }
  @MainActor func testDiagnosticsAtAX5() async throws { try await audit(.diagnostics, at: .ax5) }

  // MARK: Dark

  /// Onboarding in dark, at the default size and at AX5.
  @MainActor
  func testOnboardingInDark() async throws {
    useDarkAppearance()
    for size in [LaunchConfiguration.ContentSize.standard, .ax5] {
      let app = try await open(.onboarding, at: size)
      try audit(app, name: "dark onboarding", contentSize: size)
      app.terminate()
    }
  }

  @MainActor func testShellInDarkAtDefaultSize() async throws { try await auditShellInDark(at: .standard) }
  @MainActor func testShellInDarkAtAX5() async throws { try await auditShellInDark(at: .ax5) }

  // MARK: Steps

  enum Screen {
    case onboarding, manualEntry, confirmSheet, overview, switcher, banner, alertsFiring, estateInventory, timeline
    case settings, diagnostics

    var name: String {
      switch self {
      case .onboarding: "onboarding"
      case .manualEntry: "manual entry"
      case .confirmSheet: "confirm sheet"
      case .overview: "overview"
      case .switcher: "switcher"
      case .banner: "banner"
      case .alertsFiring: "alerts firing"
      case .estateInventory: "estate inventory"
      case .timeline: "timeline"
      case .settings: "settings"
      case .diagnostics: "diagnostics"
      }
    }

    /// For screens presented as a sheet, the sheet text known to show the iOS sheet-audit artifact.
    var sheetText: AuditAllowlist.SheetText? {
      switch self {
      case .confirmSheet: .confirmSheet
      case .switcher: .switcher
      default: nil
      }
    }

    /// The audit types for which this screen shows element-less issues from content under the tab bar (see
    /// `AuditAllowlist.underTabBar`). Every other screen gets no element-less exemption.
    var elementlessUnderTabBar: XCUIAccessibilityAuditType {
      switch self {
      case .overview, .alertsFiring, .estateInventory, .timeline, .settings: .contrast
      case .diagnostics: .textClipped
      default: []
      }
    }

    /// For a monitoring section: its tab (`AppSection` raw value) and root identifier. The Alerts and Estate roots
    /// open on their first tab, Firing and Inventory.
    var monitoringSection: (tab: String, root: String)? {
      switch self {
      case .overview: ("overview", Identifiers.overviewRoot)
      case .alertsFiring: ("alerts", Identifiers.alertsRoot)
      case .estateInventory: ("estate", Identifiers.estateRoot)
      case .timeline: ("timeline", Identifiers.timelineRoot)
      default: nil
      }
    }

    /// Screens shown before any server is saved.
    var isFirstRun: Bool {
      switch self {
      case .onboarding, .manualEntry, .confirmSheet: true
      default: false
      }
    }
  }

  /// The shell's screens in an order one launch can walk: tabs first, Diagnostics (pushed from Settings) last.
  private static let shellWalk: [Screen] = [
    .overview, .alertsFiring, .estateInventory, .timeline, .settings, .diagnostics,
  ]

  /// Opens `screen` in a fresh launch at `contentSize` and audits it.
  @MainActor
  private func audit(_ screen: Screen, at contentSize: LaunchConfiguration.ContentSize) async throws {
    let app = try await open(screen, at: contentSize)
    try audit(app, name: screen.name, contentSize: contentSize, sheetText: screen.sheetText,
              elementlessUnderTabBar: screen.elementlessUnderTabBar)
  }

  /// Launches live in dark at `contentSize` and audits every shell screen in turn.
  @MainActor
  private func auditShellInDark(at contentSize: LaunchConfiguration.ContentSize) async throws {
    useDarkAppearance()
    let app = try await open(.overview, at: contentSize)
    for screen in Self.shellWalk {
      try show(screen, in: app)
      try audit(app, name: "dark \(screen.name)", contentSize: contentSize,
                elementlessUnderTabBar: screen.elementlessUnderTabBar)
    }
  }

  /// Switches the simulator to dark until tear-down restores the previous appearance.
  @MainActor
  private func useDarkAppearance() {
    if appearanceBefore == nil { appearanceBefore = XCUIDevice.shared.appearance }
    XCUIDevice.shared.appearance = .dark
  }

  /// Launches at `contentSize` and brings `screen` to the front. First-run screens launch with no saved server; the
  /// others launch live against a mock (the banner with a forced unreachable state).
  @MainActor
  private func open(_ screen: Screen, at contentSize: LaunchConfiguration.ContentSize) async throws -> XCUIApplication {
    var configuration = LaunchConfiguration()
    configuration.contentSize = contentSize
    if screen.isFirstRun {
      let app = AppLauncher.launch(configuration)
      XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")
      try show(screen, in: app)
      return app
    }

    let harness = try await MockHarness.start(self)
    configuration.mockServers = [harness.primary.baseURL]
    if case .banner = screen { configuration.stateOverride = "unreachable" }
    let app = AppLauncher.launch(configuration)
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 15), "the chrome is missing")
    var expected = StateText.live
    if case .banner = screen { expected = StateText.unreachable }
    try await expectAttribute(chrome, NSPredicate(format: "label CONTAINS %@", expected), timeout: 15,
                              description: "contain '\(expected)'")
    try show(screen, in: app)
    return app
  }

  /// Brings `screen` to the front of a running app that shows onboarding (first-run screens) or the shell.
  @MainActor
  private func show(_ screen: Screen, in app: XCUIApplication) throws {
    switch screen {
    case .onboarding:
      break
    case .manualEntry:
      app.buttons[Identifiers.onboardingEnterAddress].tap()
      let field = app.element(Identifiers.manualEntryField)
      XCTAssertTrue(field.waitForExistence(timeout: 5), "manual entry is not shown")
      // Audit the screen ready to submit: an empty field disables Continue, and disabled controls are exempt from
      // contrast requirements, which the audit does not know.
      field.typeText("pulse.example.com")
      XCTAssertTrue(app.buttons[Identifiers.manualEntryContinue].isEnabled, "Continue is not enabled")
    case .confirmSheet:
      app.open(try XCTUnwrap(URL(string: "pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com")))
      XCTAssertTrue(app.element(Identifiers.confirmSheet).waitForExistence(timeout: 10), "the confirm sheet is not shown")
      // Audit the settled sheet, after the handshake attempt has finished.
      XCTAssertTrue(app.element(Identifiers.confirmChecking).waitForNonExistence(timeout: 15),
                    "the confirm sheet is still checking")
    case .overview, .alertsFiring, .estateInventory, .timeline:
      let (tab, root) = try XCTUnwrap(screen.monitoringSection)
      try app.sectionTab(tab).tap()
      XCTAssertTrue(app.element(root).waitForExistence(timeout: 10), "the \(screen.name) screen is not shown")
      // Audit the screen with its data, not its loading state.
      XCTAssertTrue(app.activityIndicators.firstMatch.waitForNonExistence(timeout: 15),
                    "the \(screen.name) screen is still loading")
      if case .overview = screen {
        XCTAssertTrue(app.element(Identifiers.overviewLastUpdated).waitForExistence(timeout: 10),
                      "the Overview shows no data")
      }
      // The tone is announced as text: the chrome's state is the state text, with no colour word.
      let chrome = app.element(Identifiers.chromeServer)
      XCTAssertTrue(chrome.exists, "the \(screen.name) screen has no chrome")
      for colour in ["green", "red", "yellow", "orange", "blue", "grey", "gray"] {
        XCTAssertFalse(chrome.label.lowercased().contains(colour), "the chrome names a colour: \(chrome.label)")
      }
    case .switcher:
      let chrome = app.element(Identifiers.chromeServer)
      XCTAssertTrue(chrome.waitForExistence(timeout: 5), "the chrome has no server button")
      chrome.tap()
      XCTAssertTrue(app.buttons[Identifiers.switcherDone].waitForExistence(timeout: 5), "the switcher did not open")
    case .banner:
      XCTAssertTrue(app.element(Identifiers.chromeBanner).waitForExistence(timeout: 5), "no connection banner")
    case .settings, .diagnostics:
      try app.sectionTab("settings").tap()
      XCTAssertTrue(app.element(Identifiers.settingsRoot).waitForExistence(timeout: 5), "Settings is not shown")
      if case .diagnostics = screen {
        let row = app.element(Identifiers.settingsDiagnosticsRow)
        XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row")
        row.tap()
        XCTAssertTrue(app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 5),
                      "Diagnostics is not shown")
      }
    }
  }

  /// Audits the current screen and fails with every issue the allowlist does not cover.
  @MainActor
  private func audit(_ app: XCUIApplication, name: String, contentSize: LaunchConfiguration.ContentSize,
                     sheetText: AuditAllowlist.SheetText? = nil,
                     elementlessUnderTabBar: XCUIAccessibilityAuditType = [], file: StaticString = #filePath,
                     line: UInt = #line) throws {
    var types = XCUIAccessibilityAuditType.all.subtracting(.dynamicType)
    if contentSize == .standard { types.subtract(.textClipped) }
    let tabBar = app.tabBars.firstMatch
    let tabBarFrame = tabBar.exists ? tabBar.frame : nil
    // Screen text (not the tab bar's own labels) that lies partly under the tab bar.
    let contentUnderTabBar = tabBarFrame.map { bar in
      app.staticTexts.allElementsBoundByIndex.contains { $0.frame.intersects(bar) && !bar.contains($0.frame) }
    } ?? false
    let holders = sheetText.map { $0.holderFrames(in: app) } ?? []
    var found: [String] = []
    try app.performAccessibilityAudit(for: types) { issue in
      if AuditAllowlist.ignores(issue, tabBarFrame: tabBarFrame,
                                elementlessUnderTabBar: contentUnderTabBar ? elementlessUnderTabBar : [],
                                sheetText: sheetText, sheetTextHolders: holders) { return true }
      let element = issue.element.map {
        "type \($0.elementType.rawValue) id='\($0.identifier)' label='\($0.label)' frame=\($0.frame)"
      }
      found.append("[\(issue.auditType.rawValue)] \(issue.compactDescription): \(issue.detailedDescription) — "
                   + (element ?? "no element"))
      return true
    }
    // A sheet's artifact texts are accepted (see `AuditAllowlist.SheetText`), so its screenshot is always kept for
    // the human review that judges truncation.
    if !found.isEmpty || sheetText != nil {
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = "audit-\(name)"
      shot.lifetime = .keepAlways
      add(shot)
    }
    XCTAssertTrue(found.isEmpty, "\(name): \(found.count) audit issue(s):\n" + found.joined(separator: "\n"),
                  file: file, line: line)
  }
}

/// Audit issues accepted on review. Each entry names the element identifier, the audit type and why the issue is
/// not a defect. Never used to hide a real defect.
enum AuditAllowlist {
  /// Per-element entries.
  static let entries: [(identifier: String, type: XCUIAccessibilityAuditType, reason: String)] = [
    ("switcher.done", .contrast,
     "System toolbar button drawn by the system on translucent glass in the primary label colour; the audit samples "
     + "the glass, not the backdrop the text is read against."),
    ("manualEntry.field", .textClipped,
     "A single-line text field: input longer than the field scrolls inside it by design, and the whole value is the "
     + "element's accessibility value."),
  ]

  /// Inside a presented sheet the audit reports static text as clipped even when it is drawn in full with room to
  /// spare, while the same components pass outside a sheet. A text-clipping issue on static text in a sheet is
  /// accepted only for the texts below, each of which wraps with no line limit in a sheet that scrolls: text inside
  /// an element with one of `holders` as its identifier, or text with no identified holder named by its English
  /// label. Any other clipped text in a sheet fails the audit, and the sheet's screenshot is kept for the human
  /// review that judges truncation.
  struct SheetText: Sendable {
    /// Identifier patterns (`NSPredicate` `LIKE` syntax) of the elements that hold the accepted text.
    let holders: [String]
    /// English labels of accepted text that has no identified holder.
    let labels: Set<String>

    static let confirmSheet = SheetText(
      holders: ["confirm.address", "confirm.status"],
      // Onboarding `confirm.title.external` and `confirm.body.external`.
      labels: ["Open this Pulse server?",
               "A link asked Pulse to connect to this server. Check the address before you continue."])
    static let switcher = SheetText(holders: ["server.row.*", "switcher.add"], labels: [])

    /// The frames of the holder elements currently in `app`.
    @MainActor
    func holderFrames(in app: XCUIApplication) -> [CGRect] {
      holders.flatMap { pattern in
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier LIKE %@", pattern))
          .allElementsBoundByIndex.map(\.frame)
      }
    }

    func covers(_ element: XCUIElement, holderFrames: [CGRect]) -> Bool {
      if labels.contains(element.label) { return true }
      let frame = element.frame
      return holderFrames.contains { $0.insetBy(dx: -1, dy: -1).contains(frame) }
    }
  }

  /// Content scrolled beneath the system's floating, translucent tab bar is drawn faded and cut off by the tab bar,
  /// by design; scrolling brings it out. A contrast or clipping issue is therefore accepted when its element overlaps
  /// the tab bar. The audit also reports such content with no element at all. An element-less issue is accepted
  /// only for the audit types the audited screen names (`elementlessUnderTabBar`, the types its tall AX5 rows show
  /// under the tab bar) and only while some of the screen's text lies under the tab bar; on any other screen, or
  /// for any other type, it fails the audit. A second audit after scrolling cannot replace this: at AX5 the rows are
  /// taller than the gaps between them, so no scroll position leaves the tab bar clear.
  static let underTabBar: XCUIAccessibilityAuditType = [.contrast, .textClipped]

  /// - Parameter elementlessUnderTabBar: the element-less issue types accepted for this screen, or empty when no
  ///   text lies under the tab bar.
  static func ignores(_ issue: XCUIAccessibilityAuditIssue, tabBarFrame: CGRect?,
                      elementlessUnderTabBar: XCUIAccessibilityAuditType = [], sheetText: SheetText? = nil,
                      sheetTextHolders: [CGRect] = []) -> Bool {
    if entries.contains(where: { $0.type == issue.auditType && issue.element?.identifier == $0.identifier }) {
      return true
    }
    if let sheetText, issue.auditType == .textClipped, let element = issue.element, element.exists,
       element.elementType == .staticText, sheetText.covers(element, holderFrames: sheetTextHolders) {
      return true
    }
    guard underTabBar.contains(issue.auditType), let tabBarFrame else { return false }
    guard let element = issue.element, element.exists else {
      return underTabBar.intersection(elementlessUnderTabBar).contains(issue.auditType)
    }
    return element.frame.intersects(tabBarFrame)
  }
}
