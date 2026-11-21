import XCTest
import PulseKit
import PulseMock

/// Runs the system accessibility audit on every screen of the app — onboarding, the home, each section placeholder,
/// Settings and Diagnostics — at the default text size and at the largest accessibility text size (AX5), each screen
/// in a fresh launch.
///
/// The text size is pinned by launch argument, so the audit's Dynamic Type probe (which changes the system size) is
/// skipped. At the default size its clipping check is skipped too: it predicts clipping at larger sizes, and the AX5
/// audit checks the largest size directly, clipping included.
final class AccessibilityAuditTests: XCTestCase {
  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  // MARK: Default size

  @MainActor func testOnboardingAtDefaultSize() async throws { try await audit(.onboarding, at: .standard) }
  @MainActor func testHomeAtDefaultSize() async throws { try await audit(.home, at: .standard) }
  @MainActor func testAlertsPlaceholderAtDefaultSize() async throws {
    try await audit(.placeholder("alerts"), at: .standard)
  }
  @MainActor func testEstatePlaceholderAtDefaultSize() async throws {
    try await audit(.placeholder("estate"), at: .standard)
  }
  @MainActor func testTimelinePlaceholderAtDefaultSize() async throws {
    try await audit(.placeholder("timeline"), at: .standard)
  }
  @MainActor func testSettingsAtDefaultSize() async throws { try await audit(.settings, at: .standard) }
  @MainActor func testDiagnosticsAtDefaultSize() async throws { try await audit(.diagnostics, at: .standard) }

  // MARK: AX5

  @MainActor func testOnboardingAtAX5() async throws { try await audit(.onboarding, at: .ax5) }
  @MainActor func testHomeAtAX5() async throws { try await audit(.home, at: .ax5) }
  @MainActor func testAlertsPlaceholderAtAX5() async throws { try await audit(.placeholder("alerts"), at: .ax5) }
  @MainActor func testEstatePlaceholderAtAX5() async throws { try await audit(.placeholder("estate"), at: .ax5) }
  @MainActor func testTimelinePlaceholderAtAX5() async throws { try await audit(.placeholder("timeline"), at: .ax5) }
  @MainActor func testSettingsAtAX5() async throws { try await audit(.settings, at: .ax5) }
  @MainActor func testDiagnosticsAtAX5() async throws { try await audit(.diagnostics, at: .ax5) }

  // MARK: Steps

  enum Screen {
    case onboarding, home, placeholder(String), settings, diagnostics

    var name: String {
      switch self {
      case .onboarding: "onboarding"
      case .home: "home"
      case .placeholder(let section): "\(section) placeholder"
      case .settings: "settings"
      case .diagnostics: "diagnostics"
      }
    }
  }

  /// Opens `screen` in a fresh launch at `contentSize` and audits it.
  @MainActor
  private func audit(_ screen: Screen, at contentSize: LaunchConfiguration.ContentSize) async throws {
    var configuration = LaunchConfiguration()
    configuration.contentSize = contentSize
    if case .onboarding = screen {
      let app = AppLauncher.launch(configuration)
      XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")
      try audit(app, screen: screen, contentSize: contentSize)
      return
    }

    let harness = try await MockHarness.start(self)
    configuration.mockServers = [harness.primary.baseURL]
    let app = AppLauncher.launch(configuration)
    let state = app.element(Identifiers.homeState)
    XCTAssertTrue(state.waitForExistence(timeout: 15), "the home's connection state is missing")
    try await expectLabel(state, equals: StateText.live, timeout: 15)

    switch screen {
    case .onboarding:
      break
    case .home:
      // The tone is announced as text: the state element's label is the state text, with no colour word.
      for colour in ["green", "red", "yellow", "orange", "blue", "grey", "gray"] {
        XCTAssertFalse(state.label.lowercased().contains(colour), "the state label names a colour: \(state.label)")
      }
    case .placeholder(let section):
      try app.sectionTab(section).tap()
      XCTAssertTrue(app.element(Identifiers.placeholder(section)).waitForExistence(timeout: 5),
                    "the \(section) placeholder is not shown")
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
    try audit(app, screen: screen, contentSize: contentSize)
  }

  /// Audits the current screen and fails with every issue the allowlist does not cover.
  @MainActor
  private func audit(_ app: XCUIApplication, screen: Screen, contentSize: LaunchConfiguration.ContentSize,
                     file: StaticString = #filePath, line: UInt = #line) throws {
    var types = XCUIAccessibilityAuditType.all.subtracting(.dynamicType)
    if contentSize == .standard { types.subtract(.textClipped) }
    let tabBar = app.tabBars.firstMatch
    let tabBarFrame = tabBar.exists ? tabBar.frame : nil
    // Screen text (not the tab bar's own labels) that lies partly under the tab bar.
    let contentUnderTabBar = tabBarFrame.map { bar in
      app.staticTexts.allElementsBoundByIndex.contains { $0.frame.intersects(bar) && !bar.contains($0.frame) }
    } ?? false
    var found: [String] = []
    try app.performAccessibilityAudit(for: types) { issue in
      if AuditAllowlist.ignores(issue, tabBarFrame: tabBarFrame, contentUnderTabBar: contentUnderTabBar) { return true }
      let element = issue.element.map {
        "type \($0.elementType.rawValue) id='\($0.identifier)' label='\($0.label)' frame=\($0.frame)"
      }
      found.append("[\(issue.auditType.rawValue)] \(issue.compactDescription): \(issue.detailedDescription) — "
                   + (element ?? "no element"))
      return true
    }
    if !found.isEmpty {
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = "audit-\(screen.name)"
      shot.lifetime = .keepAlways
      add(shot)
    }
    XCTAssertTrue(found.isEmpty, "\(screen.name): \(found.count) audit issue(s):\n" + found.joined(separator: "\n"),
                  file: file, line: line)
  }
}

/// Audit issues accepted on review. Each entry names the element identifier, the audit type and why the issue is
/// not a defect. Never used to hide a real defect.
enum AuditAllowlist {
  /// Per-element entries. Empty.
  static let entries: [(identifier: String, type: XCUIAccessibilityAuditType, reason: String)] = []

  /// Content scrolled beneath the system's floating, translucent tab bar is drawn faded and cut off by the tab bar,
  /// by design; scrolling brings it out. A contrast or clipping issue is therefore accepted when its element overlaps
  /// the tab bar, or when the audit names no element while some of the screen's text lies under the tab bar.
  static let underTabBar: XCUIAccessibilityAuditType = [.contrast, .textClipped]

  static func ignores(_ issue: XCUIAccessibilityAuditIssue, tabBarFrame: CGRect?, contentUnderTabBar: Bool) -> Bool {
    if entries.contains(where: { $0.type == issue.auditType && issue.element?.identifier == $0.identifier }) {
      return true
    }
    guard underTabBar.contains(issue.auditType), let tabBarFrame else { return false }
    guard let element = issue.element, element.exists else { return contentUnderTabBar }
    return element.frame.intersects(tabBarFrame)
  }
}
