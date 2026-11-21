/// Accessibility identifiers the UI tests query, copied from the app modules that apply them. The UI test bundle
/// cannot import those modules, so drift shows as a test that cannot find its element.
enum Identifiers {
  // MARK: Onboarding

  /// Onboarding, `OnboardingRoot.swift`: the first-run screen.
  static let onboardingRoot = "onboarding.root"
  /// Onboarding, `OnboardingRoot.swift`: the "Enter address" button.
  static let onboardingEnterAddress = "onboarding.enterAddress"
  /// Onboarding, `ConfirmServerSheet.swift`: the confirm sheet.
  static let confirmSheet = "confirm.sheet"
  /// Onboarding, `ConfirmServerSheet.swift`: the address block in the confirm sheet.
  static let confirmAddress = "confirm.address"
  /// Onboarding, `ConfirmServerSheet.swift`: the handshake status line.
  static let confirmStatus = "confirm.status"
  /// Onboarding, `ConfirmServerSheet.swift`: Add.
  static let confirmAdd = "confirm.add"
  /// Onboarding, `ConfirmServerSheet.swift`: Cancel.
  static let confirmCancel = "confirm.cancel"

  // MARK: AppShell

  /// AppShell, `RootView.swift`: the launch placeholder shown until the saved list is read.
  static let launching = "launching"
  /// AppShell, `TabRoot.swift`: a section's tab, `tab.<AppSection rawValue>`.
  static func tab(_ section: String) -> String { "tab.\(section)" }
  /// AppShell, `PulseChrome.swift`: the active server in the chrome.
  static let chromeServer = "chrome.server"
  /// AppShell, `PulseChrome.swift`: the server switcher button.
  static let chromeSwitcherButton = "chrome.switcherButton"

  // MARK: Home (AppShell, `HomePlaceholderView.swift`)

  static let homeRoot = "home"
  static let homeNickname = "home.nickname"
  static let homeAddress = "home.address"
  static let homeState = "home.state"
  static let homeContract = "home.contract"
  static let homeCapabilities = "home.capabilities"
  static let homeLastEvent = "home.lastEvent"
  static let homeRefreshed = "home.refreshed"
}
