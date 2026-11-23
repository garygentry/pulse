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
  /// Onboarding, `ManualEntryView.swift`: the address field.
  static let manualEntryField = "manualEntry.field"
  /// Onboarding, `ManualEntryView.swift`: Continue.
  static let manualEntryContinue = "manualEntry.continue"
  /// Onboarding, `ConfirmServerSheet.swift`: the progress row shown while the handshake runs.
  static let confirmChecking = "confirm.checking"
  /// Onboarding, `ScanView.swift` and `StubCodeScanner.swift`: the viewfinder (the stub's "Simulated camera").
  static let scanViewfinder = "scan.viewfinder"
  /// Onboarding, `ScanView.swift`: a camera-permission card, `camera.permission.<CameraPermission rawValue>`.
  static func cameraPermission(_ rawValue: String) -> String { "camera.permission.\(rawValue)" }
  /// Onboarding, `ScanView.swift`: the permission card's "Open Settings".
  static let cameraOpenSettings = "camera.openSettings"
  /// Onboarding, `ScanView.swift` (`InlineMessageView`): an inline rejection, `rejection.<RejectionMessage id>`.
  /// AppShell, `Router.swift`: the same form names the message of an external link's rejection alert.
  static func rejection(_ id: String) -> String { "rejection.\(id)" }

  // MARK: AppShell

  /// AppShell, `RootView.swift`: the launch placeholder shown until the saved list is read.
  static let launching = "launching"
  /// AppShell, `TabRoot.swift`: a section's tab, `tab.<AppSection rawValue>`.
  static func tab(_ section: String) -> String { "tab.\(section)" }
  /// AppShell, `PulseChrome.swift`: the active server in the chrome.
  static let chromeServer = "chrome.server"
  /// AppShell, `PulseChrome.swift`: the server switcher button.
  static let chromeSwitcherButton = "chrome.switcherButton"
  /// AppShell, `ConnectionBanner.swift`: the banner container.
  static let chromeBanner = "chrome.banner"
  /// AppShell, `ConnectionBanner.swift`: the banner's title and message, `chrome.banner.<Tone rawValue>`.
  static func chromeBanner(tone: String) -> String { "chrome.banner.\(tone)" }
  /// AppShell, `ConnectionBanner.swift`: the banner's Retry.
  static let chromeRetry = "chrome.retry"
  /// AppShell, `StateView.swift`: a section's state view, `stateView.<Tone rawValue>`.
  static func stateView(tone: String) -> String { "stateView.\(tone)" }
  /// AppShell, `StateView.swift`: the state view's Retry.
  static let stateViewRetry = "stateView.retry"

  // MARK: Monitoring

  /// Monitoring, `Overview/OverviewRoot.swift`: the Overview section root.
  static let overviewRoot = "overview.root"
  /// Monitoring, `Overview/OverviewHeader.swift`: the header's "Updated <age>" text, shown once overview data has
  /// loaded.
  static let overviewLastUpdated = "overview.lastUpdated"
  /// Monitoring, `Alerts/AlertsRoot.swift`: the Alerts section root.
  static let alertsRoot = "alerts.root"
  /// Monitoring, `Estate/EstateRoot.swift`: the Estate section root.
  static let estateRoot = "estate.root"
  /// Monitoring, `Timeline/TimelineRoot.swift`: the Timeline section root.
  static let timelineRoot = "timeline.root"

  // MARK: Server list and switcher

  /// AppShell, `ServerRow.swift`: the prefix of a saved server's row, `server.row.<ServerID>`.
  static let serverRowPrefix = "server.row."
  /// AppShell, `ServerSwitcher.swift`: Done.
  static let switcherDone = "switcher.done"
  /// Onboarding, `AddServerFlow.swift`: the add-server sheet.
  static let addServerRoot = "addServer.root"
  /// Onboarding, `AddServerFlow.swift`: the add-server sheet's Cancel.
  static let addServerCancel = "addServer.cancel"

  // MARK: Settings and Diagnostics

  /// Settings, `SettingsRoot.swift`: the list.
  static let settingsRoot = "settings.root"
  /// Settings, `ServersSection.swift`: "Add server".
  static let settingsServersAdd = "settings.servers.add"
  /// Settings, `RenameSheet.swift`: the sheet, its field, Save and Cancel.
  static let settingsRenameSheet = "settings.rename.sheet"
  static let settingsRenameField = "settings.rename.field"
  static let settingsRenameSave = "settings.rename.save"
  static let settingsRenameCancel = "settings.rename.cancel"
  /// Settings, `SettingsRoot.swift`: the removal confirmation's Remove and Cancel.
  static let settingsRemoveConfirm = "settings.remove.confirm"
  static let settingsRemoveCancel = "settings.remove.cancel"
  /// Settings, `AboutSection.swift`: the version and contract rows.
  static let settingsAboutVersion = "settings.about.version"
  static let settingsAboutContract = "settings.about.contract"
  /// Settings, `SettingsRoot.swift`: the Diagnostics row.
  static let settingsDiagnosticsRow = "settings.diagnostics.row"
  /// Diagnostics, `DiagnosticsView.swift`: the list.
  static let diagnosticsRoot = "diagnostics.root"
  /// Diagnostics, `DiagnosticsView.swift`: Retry.
  static let diagnosticsRetry = "diagnostics.retry"
  /// Diagnostics, `DiagnosticsView.swift`: rows, each one accessibility element reading "<label>, <value>".
  static let diagnosticsRequiredContract = "diagnostics.requiredContract"
  static let diagnosticsServerName = "diagnostics.serverName"
  static let diagnosticsServerContract = "diagnostics.serverContract"
  static let diagnosticsCapabilities = "diagnostics.capabilities"
  static let diagnosticsState = "diagnostics.state"
  static let diagnosticsStateDetail = "diagnostics.stateDetail"
  static let diagnosticsDuration = "diagnostics.duration"
  static let diagnosticsErrorCause = "diagnostics.error.cause"
}
