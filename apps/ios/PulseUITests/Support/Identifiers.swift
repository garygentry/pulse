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
  /// AppShell, `SwitchBanner.swift`: the transient "Switched to <nickname>" capsule after a link changed server.
  static let switchBanner = "switch.banner"
  /// AppShell, `StateView.swift`: a section's state view, `stateView.<Tone rawValue>`.
  static func stateView(tone: String) -> String { "stateView.\(tone)" }
  /// AppShell, `StateView.swift`: the state view's Retry.
  static let stateViewRetry = "stateView.retry"
  /// AppShell, `Router.swift` / `RootView.swift`: the message of the "Couldn't open link" alert for a failed route.
  static let routeAlert = "route.alert"
  /// AppShell, `ShellStrings.swift` (`route.alert.title`): that alert's title, which is how the tests find it (SwiftUI
  /// does not expose an alert's identifiers).
  static let routeAlertTitle = "Couldn't open link"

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
  /// Monitoring, `Overview/FiringStripView.swift` and `Overview/OverviewGridView.swift`: the incomplete markers.
  static let overviewFiringIncomplete = "overview.firing.incomplete"
  static let overviewGridIncompleteHosts = "overview.grid.incompleteHosts"
  static let overviewGridIncompleteServices = "overview.grid.incompleteServices"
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
  /// Monitoring, `Alerts/FiringTab.swift`, `CatalogTab.swift` and `SilencesTab.swift`: the incomplete markers.
  static let alertsFiringIncomplete = "alerts.firing.incomplete"
  static let alertsCatalogIncomplete = "alerts.catalog.incomplete"
  static let alertsSilencesIncomplete = "alerts.silences.incomplete"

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

  // MARK: Estate

  /// Monitoring, `Estate/EstateRoot.swift`: the Inventory / Coverage / Findings picker, the freshness row and the
  /// time-zone fallback marker.
  static let estateTabs = "estate.tabs"
  static let estateFreshness = "estate.freshness"
  static let estateTzFallback = "estate.tzFallback"
  /// Monitoring, `Estate/InventoryTab.swift`: a class-run header, `estate.inventory.classHeader.<n>`.
  static func estateClassHeader(_ index: Int) -> String { "estate.inventory.classHeader.\(index)" }
  /// Monitoring, `Estate/InventoryTab.swift`: a host row (`estate.inventory.host.<n>`) and its services chevron.
  static func estateHost(_ index: Int) -> String { "estate.inventory.host.\(index)" }
  static func estateHostDisclosure(_ index: Int) -> String { "estate.inventory.host.\(index).disclosure" }
  /// Monitoring, `Estate/InventoryTab.swift`: a service row under host `n`, `estate.inventory.service.<n>.<m>`.
  static func estateService(_ host: Int, _ index: Int) -> String { "estate.inventory.service.\(host).\(index)" }
  /// Monitoring, `Estate/InventoryTab.swift`: the prefix of every host row.
  static let estateHostPrefix = "estate.inventory.host."
  /// Monitoring, `Estate/InventoryTab.swift`: the coverage and live part markers.
  static let estateInventoryCoveragePart = "estate.inventory.partMarker.coverage"
  static let estateInventoryLivePart = "estate.inventory.partMarker.live"
  /// Monitoring, `Estate/InventoryTab.swift`: the incomplete marker and the list states.
  static let estateInventoryIncomplete = "estate.inventory.incomplete"
  static let estateInventoryEmpty = "estate.inventory.empty"
  static let estateInventoryFilteredEmpty = "estate.inventory.filteredEmpty"
  static let estateInventoryClearSearch = "estate.inventory.clearSearch"
  /// Monitoring, `Estate/InventoryTab.swift`: the relationships picker and a channel row
  /// (`estate.relationships.channel.<n>`, with `.credential` for its credential display).
  static let estateRelationshipsPicker = "estate.relationships.picker"
  static func estateChannel(_ index: Int) -> String { "estate.relationships.channel.\(index)" }
  static func estateChannelCredential(_ index: Int) -> String { "estate.relationships.channel.\(index).credential" }
  /// Monitoring, `Estate/CoverageTab.swift`: the part marker, a class total, a bucket and the empty state.
  static let estateCoveragePart = "estate.coverage.partMarker"
  static func estateCoverageClassTotal(_ index: Int) -> String { "estate.coverage.classTotal.\(index)" }
  static func estateCoverageBucket(_ bucket: String) -> String { "estate.coverage.bucket.\(bucket)" }
  static let estateCoverageEmpty = "estate.coverage.empty"
  /// Monitoring, `Estate/CoverageTab.swift`: the declared-versus-scraped part marker, a row (`…declared.<n>`) and the
  /// all-agree state.
  static let estateDeclaredPart = "estate.coverage.declared.partMarker"
  static func estateDeclared(_ index: Int) -> String { "estate.coverage.declared.\(index)" }
  static let estateDeclaredAgree = "estate.coverage.declared.agree"
  /// Monitoring, `Estate/FindingsTab.swift`: Filter, Clear, the filter sheet and its severity toggles
  /// (`estate.findings.severity.<raw>`), a row (`estate.findings.row.<n>`), the part marker and the states.
  static let estateFindingsFilter = "estate.findings.filter"
  static let estateFindingsClear = "estate.findings.clear"
  static let estateFindingsSheet = "estate.findings.sheet"
  static func estateFindingsSeverity(_ raw: String) -> String { "estate.findings.severity.\(raw)" }
  static func estateFindingsRow(_ index: Int) -> String { "estate.findings.row.\(index)" }
  static let estateFindingsPart = "estate.findings.partMarker"
  static let estateFindingsEmpty = "estate.findings.empty"
  static let estateFindingsFilteredEmpty = "estate.findings.filteredEmpty"
  static let estateFindingsFilteredEmptyClear = "estate.findings.filteredEmpty.clear"
  /// Monitoring, `Estate/CoverageTab.swift` and `Estate/FindingsTab.swift`: the incomplete markers.
  static let estateDeclaredIncomplete = "estate.coverage.declared.incomplete"
  static let estateFindingsIncomplete = "estate.findings.incomplete"

  // MARK: Timeline

  /// Monitoring, `Timeline/TimelineToolbar.swift`: the range picker, the live state, the pause toggle, the
  /// out-of-history notice and the time-zone fallback marker.
  static let timelineRange = "timeline.range"
  static let timelineLiveState = "timeline.liveState"
  static let timelinePauseToggle = "timeline.pauseToggle"
  static let timelineOutOfHistory = "timeline.outOfHistory"
  static let timelineTzFallback = "timeline.tzFallback"
  /// Monitoring, `Timeline/TimelineRoot.swift`: the no-lanes state.
  static let timelineEmpty = "timeline.empty"
  /// Monitoring, `Timeline/LaneRow.swift`: a host lane (`timeline.lane.host.<n>`) and its services chevron.
  static func timelineHostLane(_ index: Int) -> String { "timeline.lane.host.\(index)" }
  static func timelineHostDisclosure(_ index: Int) -> String { "timeline.lane.host.\(index).disclosure" }
  /// Monitoring, `Timeline/LaneRow.swift`: a service lane under host `n`, `timeline.lane.service.<n>.<m>`.
  static func timelineServiceLane(_ host: Int, _ index: Int) -> String { "timeline.lane.service.\(host).\(index)" }
  /// Monitoring, `Timeline/LaneRow.swift`: the prefixes of every host lane and every domain lane.
  static let timelineHostLanePrefix = "timeline.lane.host."
  static let timelineDomainLanePrefix = "timeline.lane.domain."
  /// Monitoring, `Timeline/LaneRow.swift`: the Domains header, its chevron and a domain lane.
  static let timelineDomains = "timeline.domains"
  static let timelineDomainsDisclosure = "timeline.domains.disclosure"
  static func timelineDomainLane(_ index: Int) -> String { "timeline.lane.domain.\(index)" }
  /// Monitoring, `Timeline/SwimlaneView.swift`: the swimlane, a severity row and an interval
  /// (`timeline.swimlane.interval.<severity>.<n>`).
  static let timelineSwimlane = "timeline.swimlane"
  static func timelineSwimRow(_ severity: String) -> String { "timeline.swimlane.row.\(severity)" }
  static func timelineInterval(_ severity: String, _ index: Int) -> String {
    "timeline.swimlane.interval.\(severity).\(index)"
  }
  /// Monitoring, `Timeline/SwimlaneView.swift`: the prefix of every swimlane interval element.
  static let timelineIntervalPrefix = "timeline.swimlane.interval."
  /// Monitoring, `Timeline/TimelineRoot.swift`: the lane and domain incomplete markers.
  static let timelineLanesIncomplete = "timeline.lanes.incomplete"
  static let timelineDomainsIncomplete = "timeline.domains.incomplete"

  // MARK: Target detail

  /// Monitoring, `Detail/TargetDetailView.swift`: the absent state and its "Show Estate".
  static let targetDetailNotInEstate = "targetDetail.notInEstate"
  static let targetDetailShowEstate = "targetDetail.showEstate"
  /// Monitoring, `Detail/TargetDetailView.swift`: a section's header, `targetDetail.section.<TargetDetailSection>`.
  static func targetDetailSection(_ section: String) -> String { "targetDetail.section.\(section)" }
  /// Monitoring, `Detail/TargetDetailSections.swift`: the status section.
  static let targetDetailStatus = "targetDetail.status"
  static let targetDetailLive = "targetDetail.live"
  /// Monitoring, `Detail/TargetDetailSections.swift`: signals, alerts and "Show in Alerts", checks
  /// (`targetDetail.check.<n>`), facts, the owning-host link, services and artifacts.
  static let targetDetailSignals = "targetDetail.signals"
  static let targetDetailAlerts = "targetDetail.alerts"
  static func targetDetailAlert(_ index: Int) -> String { "targetDetail.alert.\(index)" }
  static let targetDetailShowInAlerts = "targetDetail.alerts.showInAlerts"
  static let targetDetailChecks = "targetDetail.checks"
  static func targetDetailCheck(_ index: Int) -> String { "targetDetail.check.\(index)" }
  static let targetDetailFacts = "targetDetail.facts"
  static let targetDetailHostLink = "targetDetail.hostLink"
  static let targetDetailServices = "targetDetail.services"
  static func targetDetailService(_ index: Int) -> String { "targetDetail.service.\(index)" }
  static let targetDetailArtifacts = "targetDetail.artifacts"
  /// Monitoring, `Detail/TargetDetailSections.swift`: the charts section, a link button
  /// (`targetDetail.link.<grafana|ingress>`) and "Link unavailable".
  static let targetDetailCharts = "targetDetail.charts"
  static func targetDetailLink(_ kind: String) -> String { "targetDetail.link.\(kind)" }
  static let targetDetailLinkUnavailable = "targetDetail.link.unavailable"

  // MARK: Charts

  /// Monitoring, `Charts/HistoryChart.swift` and `Charts/ChartFailureView.swift`: a chart's parts,
  /// `chart.<query>[.<part>]`, where `query` is the query raw value, `alerts` or `checks`.
  static func chart(_ query: String) -> String { "chart.\(query)" }
  static func chart(_ query: String, _ part: String) -> String { "chart.\(query).\(part)" }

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
  /// Diagnostics, `DiagnosticsView.swift`: the "Recent read failures" section, its empty state and one row per
  /// source, `diagnostics.readFailure.<view.<raw>|history.<key>>`.
  static let diagnosticsReadFailures = "diagnostics.readFailures"
  static let diagnosticsReadFailuresNone = "diagnostics.readFailures.none"
  static func diagnosticsReadFailure(_ sourceKey: String) -> String { "diagnostics.readFailure.\(sourceKey)" }
  static let diagnosticsReadFailurePrefix = "diagnostics.readFailure."

  // MARK: Notifications (Settings section)

  /// Notifications, `Views/NotificationsSettingsSection.swift`: the section header.
  static let notificationsHeader = "notifications.header"
  /// Notifications, `Views/NotificationsSettingsSection.swift`: the status group (label and detail lines).
  static let notificationsStatus = "notifications.status"
  /// Notifications, `Views/NotificationStatusLabel.swift`: the status label, `notifications.status.<identifierKey>`
  /// (removedByServer, needsPermission, unavailableOnServer, registrationFailed, refreshOverdue,
  /// preferencesPendingSync, settingUp, on, off).
  static func notificationsStatus(_ key: String) -> String { "notifications.status.\(key)" }
  /// Notifications, `Views/NotificationsSettingsSection.swift`: the push server row, Open iOS Settings, the Time
  /// Sensitive note and the removed status's Dismiss.
  static let notificationsServer = "notifications.server"
  static let notificationsOpenSettings = "notifications.openSettings"
  static let notificationsTimeSensitiveNote = "notifications.timeSensitiveNote"
  static let notificationsRemovedDismiss = "notifications.removed.dismiss"
  /// Notifications, `Views/NotificationsSettingsSection.swift`: Turn off, its dialog's Confirm and Cancel, and the
  /// progress row shown while it runs.
  static let notificationsTurnOff = "notifications.turnOff"
  static let notificationsTurnOffConfirm = "notifications.turnOff.confirm"
  static let notificationsTurnOffCancel = "notifications.turnOff.cancel"
  static let notificationsTurnOffProgress = "notifications.turnOff.progress"
  /// Notifications, `Views/PreferencesRows.swift`: the header, a severity toggle (`notifications.pref.<critical|
  /// warning|info>`), the pending row and the unknown-severity note.
  static let notificationsPrefsHeader = "notifications.prefs.header"
  static func notificationsPref(_ severity: String) -> String { "notifications.pref.\(severity)" }
  static let notificationsPrefPending = "notifications.pref.pending"
  static let notificationsPrefUnknownNote = "notifications.pref.unknownNote"
  /// Notifications, `Views/NotificationsSettingsSection.swift`: the warnings header, a warning row
  /// (`notifications.warning.<uuid>`) and its Dismiss (`….dismiss`).
  static let notificationsWarningsHeader = "notifications.warnings.header"
  static let notificationsWarningPrefix = "notifications.warning."
  static func notificationsWarning(_ uuid: String) -> String { "notifications.warning.\(uuid)" }
  static func notificationsWarningDismiss(_ uuid: String) -> String { "notifications.warning.\(uuid).dismiss" }
  /// Settings, `ServersSection.swift`: the push server marker's container, `settings.server.accessory.<ServerID>`.
  static let settingsServerAccessoryPrefix = "settings.server.accessory."

  // MARK: Notifications (pairing sheet)

  /// Notifications, `Views/PairingSheet.swift`: the sheet root.
  static let pairingSheet = "pairing.sheet"
  /// Notifications, `Views/EnablePushSheet.swift`, `MoveConfirmation.swift`, `RepairConfirmation.swift`: the
  /// confirmation roots.
  static let pairingEnable = "pairing.enable"
  static let pairingMove = "pairing.move"
  static let pairingRepair = "pairing.repair"
  /// Notifications, `Views/PairingSheet.swift`: the confirmation's title, message, Confirm and Not Now.
  static let pairingTitle = "pairing.title"
  static let pairingMessage = "pairing.message"
  static let pairingConfirm = "pairing.confirm"
  static let pairingDecline = "pairing.decline"
  /// Notifications, `Views/PairingSheet.swift`: the display-name field, its problem line and its footer.
  static let pairingDisplayNameField = "pairing.displayName.field"
  static let pairingDisplayNameProblem = "pairing.displayName.problem"
  static let pairingDisplayNameFooter = "pairing.displayName.footer"
  /// Notifications, `Views/PairingSheet.swift`: the working step.
  static let pairingWorking = "pairing.working"
  /// Notifications, `Views/PermissionGuidance.swift`: the guidance root and its parts.
  static let pairingPermission = "pairing.permission"
  static let pairingPermissionTitle = "pairing.permission.title"
  static let pairingPermissionCause = "pairing.permission.cause"
  static let pairingPermissionNext = "pairing.permission.next"
  static let pairingPermissionOpenSettings = "pairing.permission.openSettings"
  static let pairingPermissionDone = "pairing.permission.done"
  /// Notifications, `Views/PairingResultView.swift`: the result root, `pairing.result.<key>` (redeemed,
  /// redeemedNotRegistered, tokenRefused, capReached, rateLimited, pushUnavailable, notSetUp, unreachable, timedOut,
  /// serverError, storageFailed, serverRemoved, notReady).
  static func pairingResult(_ key: String) -> String { "pairing.result.\(key)" }
  /// Notifications, `Views/PairingResultView.swift`: the result's parts.
  static let pairingResultTitle = "pairing.result.title"
  static let pairingResultCause = "pairing.result.cause"
  static let pairingResultNext = "pairing.result.next"
  static let pairingResultOrphan = "pairing.result.orphan"
  static let pairingResultReleased = "pairing.result.released"
  static let pairingResultOldServer = "pairing.result.oldServer"
  static let pairingResultDone = "pairing.result.done"

  // MARK: Notifications (payload-only sheet)

  /// Notifications, `Views/PayloadOnlySheet.swift`: the sheet, its content and Done.
  static let payloadOnlySheet = "payloadOnly.sheet"
  static let payloadOnlyView = "payloadOnly.view"
  static let payloadOnlyDone = "payloadOnly.done"
  /// Notifications, `Views/PayloadOnlySheet.swift`: the two labels.
  static let payloadOnlyLabelUnreachable = "payloadOnly.label.unreachable"
  static let payloadOnlyLabelNoLongerConnected = "payloadOnly.label.noLongerConnected"
  /// Notifications, `Views/PayloadOnlySheet.swift`: the payload's parts.
  static let payloadOnlyTitle = "payloadOnly.title"
  static let payloadOnlyBody = "payloadOnly.body"
  static let payloadOnlySeverity = "payloadOnly.severity"
  static let payloadOnlyStatus = "payloadOnly.status"
  static let payloadOnlyServer = "payloadOnly.server"
  static let payloadOnlyReceived = "payloadOnly.received"
  static let payloadOnlyHandoff = "payloadOnly.handoff"

  // MARK: Notices

  /// AppShell, `Components/NoticeBanner.swift`: the banner root, its title and message
  /// (`notice.banner.<Tone rawValue>`) and Dismiss.
  static let noticeBanner = "notice.banner"
  static func noticeBanner(tone: String) -> String { "notice.banner.\(tone)" }
  static let noticeDismiss = "notice.dismiss"

  // MARK: Notifications (diagnostics)

  /// Notifications, `Views/NotificationDiagnosticsSection.swift`: the group header and a row,
  /// `diagnostics.notifications.<server|deviceID|state|environment|lastRefresh|lastError|pending|permission|
  /// lastBackground>`.
  static let diagnosticsNotifications = "diagnostics.notifications"
  static func diagnosticsNotifications(_ row: String) -> String { "diagnostics.notifications.\(row)" }

  // MARK: Glance (diagnostics)

  /// Glance, `Diagnostics/GlanceDiagnosticsSection.swift`: the group header, one row per saved server
  /// (`diagnostics.glance.server.<ServerID>`), the last write, followed alerts and widget records.
  static let diagnosticsGlanceHeader = "diagnostics.glance.header"
  static let diagnosticsGlanceServerPrefix = "diagnostics.glance.server."
  static let diagnosticsGlanceLastWrite = "diagnostics.glance.lastWrite"
  static func diagnosticsGlanceFollow(_ fingerprint: String) -> String { "diagnostics.glance.follow.\(fingerprint)" }
  static func diagnosticsGlanceWidget(kind: String, selection: String) -> String {
    "diagnostics.glance.widget.\(kind).\(selection)"
  }
}
