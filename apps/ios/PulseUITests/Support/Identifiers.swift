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
  /// Monitoring, `Detail/TargetDetailView.swift`: the target detail root.
  static let targetDetailRoot = "targetDetail.root"

  // MARK: Overview

  /// Monitoring, `Overview/OverviewHeader.swift`: the header container.
  static let overviewHeader = "overview.header"
  /// Monitoring, `Overview/OverviewHeader.swift`: the estate name (the screen's one header).
  static let overviewEstateName = "overview.estateName"
  /// Monitoring, `Overview/OverviewHeader.swift`: "Time zone: <zone>".
  static let overviewTimezone = "overview.timezone"
  /// Monitoring, `Overview/OverviewHeader.swift`: the time-zone fallback marker.
  static let overviewTzFallback = "overview.tzFallback"
  /// Monitoring, `Overview/OverviewHeader.swift`: the server's generation time.
  static let overviewGeneratedAt = "overview.generatedAt"
  /// Monitoring, `Overview/StatHeader.swift`: the stat cards container.
  static let overviewStats = "overview.stats"
  /// Monitoring, `Overview/StatHeader.swift`: one stat card, `overview.stat.<hosts|services|firing|coverage|engine>`.
  static func overviewStat(_ kind: String) -> String { "overview.stat.\(kind)" }
  /// Monitoring, `Overview/FiringStripView.swift`: the firing strip.
  static let overviewFiring = "overview.firing"
  /// Monitoring, `Overview/FiringStripView.swift`: "No firing alerts" (only when the alert source is current).
  static let overviewFiringEmpty = "overview.firing.empty"
  /// Monitoring, `Overview/FiringStripView.swift`: the not-current notice.
  static let overviewFiringNotCurrent = "overview.firing.notCurrent"
  /// Monitoring, `Overview/FiringStripView.swift`: a firing row, `overview.firing.row.<i>`.
  static func overviewFiringRow(_ index: Int) -> String { "overview.firing.row.\(index)" }
  /// Monitoring, `Overview/OverviewGridView.swift`: the grid.
  static let overviewGrid = "overview.grid"
  /// Monitoring, `Overview/OverviewGridView.swift`: the no-hosts state.
  static let overviewGridEmpty = "overview.grid.empty"
  /// Monitoring, `Overview/OverviewGridView.swift`: a group's disclosure, `overview.group.<gi>`.
  static func overviewGroup(_ index: Int) -> String { "overview.group.\(index)" }
  /// Monitoring, `Overview/HostCell.swift`: the prefix of a host cell, `overview.host.<gi>.<hi>`.
  static let overviewHostPrefix = "overview.host."
  /// Monitoring, `Overview/HostCell.swift`: the prefix of a service chip, `overview.service.<gi>.<hi>.<si>`.
  static let overviewServicePrefix = "overview.service."
  /// Monitoring, `Overview/GroupControls.swift`: the "Group by" and "Sort by" pickers.
  static let overviewGroupBy = "overview.groupBy"
  static let overviewSortBy = "overview.sortBy"

  // MARK: Alerts

  /// Monitoring, `Alerts/AlertsRoot.swift`: the Firing / Catalog / Silences picker.
  static let alertsTabs = "alerts.tabs"
  /// Monitoring, `Alerts/FiringTab.swift`: the filter toolbar button ("Filters" / "Filters (N)").
  static let alertsFilters = "alerts.filters"
  /// Monitoring, `Alerts/FiringTab.swift`: the active-filters row and its "Clear all".
  static let alertsActiveFilters = "alerts.activeFilters"
  static let alertsClearFilters = "alerts.clearFilters"
  /// Monitoring, `Alerts/FiringTab.swift`: the Firing list.
  static let alertsFiringList = "alerts.firing.list"
  /// Monitoring, `Alerts/FiringTab.swift`: a Firing row, `alerts.firing.row.<i>`.
  static func alertsFiringRow(_ index: Int) -> String { "alerts.firing.row.\(index)" }
  /// Monitoring, `Alerts/FiringTab.swift`: the no-firing-alerts state.
  static let alertsFiringEmpty = "alerts.firing.empty"
  /// Monitoring, `Alerts/FiringTab.swift`: the filtered-empty state and its Clear (`EmptyListView`, `<id>.clear`).
  static let alertsFiringFilteredEmpty = "alerts.firing.filteredEmpty"
  static let alertsFiringFilteredEmptyClear = "alerts.firing.filteredEmpty.clear"
  /// Monitoring, `Alerts/FacetSheet.swift`: the sheet, Clear all and Done.
  static let alertsFacetSheet = "alerts.facetSheet"
  static let alertsFacetSheetClearAll = "alerts.facetSheet.clearAll"
  static let alertsFacetSheetDone = "alerts.facetSheet.done"
  /// Monitoring, `Alerts/FacetSheet.swift`: a facet's value row, `alerts.facet.<facet>.value.<i>`.
  static func alertsFacetValue(_ facet: String, _ index: Int) -> String { "alerts.facet.\(facet).value.\(index)" }
  /// Monitoring, `Alerts/FacetSheet.swift`: the prefix of every value row of `facet`.
  static func alertsFacetValuePrefix(_ facet: String) -> String { "alerts.facet.\(facet).value." }
  /// Monitoring, `Alerts/CatalogTab.swift`: the Catalog list, a rule row (`alerts.catalog.row.<i>`) and the empty state.
  static let alertsCatalogList = "alerts.catalog.list"
  static func alertsCatalogRow(_ index: Int) -> String { "alerts.catalog.row.\(index)" }
  static let alertsCatalogEmpty = "alerts.catalog.empty"
  /// Monitoring, `Alerts/SilencesTab.swift`: the Silences list, a silence row (`alerts.silences.row.<i>`) and the
  /// empty state.
  static let alertsSilencesList = "alerts.silences.list"
  static func alertsSilencesRow(_ index: Int) -> String { "alerts.silences.row.\(index)" }
  static let alertsSilencesEmpty = "alerts.silences.empty"

  // MARK: Alert detail

  /// Monitoring, `Alerts/AlertDetailView.swift`: the detail root.
  static let alertDetailRoot = "alertDetail.root"
  /// Monitoring, `Alerts/AlertDetailView.swift`: the "No longer active" banner and its "Show firing alerts".
  static let alertDetailNoLongerActive = "alertDetail.noLongerActive"
  static let alertDetailOpenAlerts = "alertDetail.noLongerActive.openAlerts"
  /// Monitoring, `Alerts/AlertDetailSections.swift`: identity rows.
  static let alertDetailName = "alertDetail.name"
  static let alertDetailSeverity = "alertDetail.severity"
  static let alertDetailState = "alertDetail.state"
  static let alertDetailTarget = "alertDetail.target"
  static let alertDetailStarted = "alertDetail.started"
  static let alertDetailSummary = "alertDetail.summary"
  /// Monitoring, `Alerts/AlertDetailSections.swift`: the acknowledgement section and its "By" row.
  static let alertDetailAck = "alertDetail.ack"
  static let alertDetailAckBy = "alertDetail.ack.by"
  /// Monitoring, `Alerts/AlertDetailSections.swift`: the labels section, a label row and an annotation row.
  static let alertDetailLabels = "alertDetail.labels"
  static func alertDetailLabel(_ index: Int) -> String { "alertDetail.label.\(index)" }
  static func alertDetailAnnotation(_ index: Int) -> String { "alertDetail.annotation.\(index)" }
  /// Monitoring, `Alerts/AlertDetailSections.swift`: the routing section and its parts.
  static let alertDetailRouting = "alertDetail.routing"
  static let alertDetailRoutingExpected = "alertDetail.routing.expected"
  static let alertDetailRoutingNotDeclared = "alertDetail.routing.notDeclared"
  static let alertDetailRoutingActual = "alertDetail.routing.actual"
  static let alertDetailRoutingMismatch = "alertDetail.routing.mismatch"
  /// Monitoring, `Alerts/AlertDetailSections.swift`: the matching-silences section, a silence card and the
  /// missing-silences count.
  static let alertDetailSilences = "alertDetail.silences"
  static func alertDetailSilence(_ index: Int) -> String { "alertDetail.silence.\(index)" }
  static let alertDetailSilencesMissing = "alertDetail.silences.missing"
  /// Monitoring, `Alerts/AlertDetailSections.swift`: the firing-history section.
  static let alertDetailHistory = "alertDetail.history"
  /// Monitoring, `Alerts/AlertDetailSections.swift`: the related-alerts section and its states.
  static let alertDetailRelated = "alertDetail.related"
  static let alertDetailRelatedNoTarget = "alertDetail.related.noTarget"
  static let alertDetailRelatedEmpty = "alertDetail.related.empty"
  static func alertDetailRelatedRow(_ index: Int) -> String { "alertDetail.related.row.\(index)" }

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
