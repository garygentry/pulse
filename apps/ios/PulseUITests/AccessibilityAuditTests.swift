import XCTest
import PulseKit
import PulseMock

/// Runs the system accessibility audit on every screen of the app — onboarding, the monitoring screens (Overview;
/// Alerts Firing, Catalog, Silences and the facet sheet; alert detail active and no longer active; Estate Inventory,
/// Coverage and Findings; Timeline live and paused; target detail for a host, a service and a target not in the
/// estate; a failed chart), Settings and Diagnostics (with recent read failures) — at the default text size and at
/// the largest accessibility text size (AX5), each screen in a fresh launch. Every monitoring screen is audited in
/// light and in dark. Manual entry, the confirm sheet, the server switcher and a connection banner are audited at AX5.
/// The shell dark tests walk the tab roots, Settings and Diagnostics in one launch per size.
///
/// The Settings side of notifications is audited too: Settings › Notifications in each status (on, off, needs
/// permission, and the six seeded problem and transitional statuses in one loop), with an old-server warning, the
/// removed notice over the Overview, and the Notifications group in Diagnostics. So are the notification sheets: the
/// enable, move and re-pair confirmations, the permission guidance, the timed-out, server-removed, not-ready,
/// not-registered and old-server-warning results, and both payload-only labels. `NotificationsScreens` launches and
/// navigates to each, and clears the push state when the test ends.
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
  @MainActor func testSettingsAtDefaultSize() async throws { try await audit(.settings, at: .standard) }
  @MainActor func testDiagnosticsAtDefaultSize() async throws { try await audit(.diagnostics, at: .standard) }

  // MARK: AX5

  @MainActor func testOnboardingAtAX5() async throws { try await audit(.onboarding, at: .ax5) }
  @MainActor func testManualEntryAtAX5() async throws { try await audit(.manualEntry, at: .ax5) }
  @MainActor func testConfirmSheetAtAX5() async throws { try await audit(.confirmSheet, at: .ax5) }
  @MainActor func testSwitcherAtAX5() async throws { try await audit(.switcher, at: .ax5) }
  @MainActor func testBannerAtAX5() async throws { try await audit(.banner, at: .ax5) }
  @MainActor func testSettingsAtAX5() async throws { try await audit(.settings, at: .ax5) }
  @MainActor func testDiagnosticsAtAX5() async throws { try await audit(.diagnostics, at: .ax5) }

  // MARK: Dark

  /// Onboarding in dark, at the default size and at AX5.
  @MainActor
  func testOnboardingInDark() async throws {
    useAppearance(.dark)
    for size in [LaunchConfiguration.ContentSize.standard, .ax5] {
      let app = try await open(.onboarding, at: size)
      try audit(app, name: "dark onboarding", contentSize: size)
      app.terminate()
    }
  }

  @MainActor func testShellInDarkAtDefaultSize() async throws { try await auditShellInDark(at: .standard) }
  @MainActor func testShellInDarkAtAX5() async throws { try await auditShellInDark(at: .ax5) }

  // MARK: Monitoring screens

  // Each screen at the default size and at AX5, in light and in dark, each case one launch.

  @MainActor func testOverviewAtDefaultSize() async throws {
    try await audit(.overview, at: .standard)
  }
  @MainActor func testOverviewAtAX5() async throws {
    try await audit(.overview, at: .ax5)
  }
  @MainActor func testOverviewInDarkAtDefaultSize() async throws {
    try await audit(.overview, at: .standard, dark: true)
  }
  @MainActor func testOverviewInDarkAtAX5() async throws {
    try await audit(.overview, at: .ax5, dark: true)
  }

  @MainActor func testAlertsFiringAtDefaultSize() async throws {
    try await audit(.alertsFiring, at: .standard)
  }
  @MainActor func testAlertsFiringAtAX5() async throws {
    try await audit(.alertsFiring, at: .ax5)
  }
  @MainActor func testAlertsFiringInDarkAtDefaultSize() async throws {
    try await audit(.alertsFiring, at: .standard, dark: true)
  }
  @MainActor func testAlertsFiringInDarkAtAX5() async throws {
    try await audit(.alertsFiring, at: .ax5, dark: true)
  }

  @MainActor func testAlertsCatalogAtDefaultSize() async throws {
    try await audit(.alertsCatalog, at: .standard)
  }
  @MainActor func testAlertsCatalogAtAX5() async throws {
    try await audit(.alertsCatalog, at: .ax5)
  }
  @MainActor func testAlertsCatalogInDarkAtDefaultSize() async throws {
    try await audit(.alertsCatalog, at: .standard, dark: true)
  }
  @MainActor func testAlertsCatalogInDarkAtAX5() async throws {
    try await audit(.alertsCatalog, at: .ax5, dark: true)
  }

  @MainActor func testAlertsSilencesAtDefaultSize() async throws {
    try await audit(.alertsSilences, at: .standard)
  }
  @MainActor func testAlertsSilencesAtAX5() async throws {
    try await audit(.alertsSilences, at: .ax5)
  }
  @MainActor func testAlertsSilencesInDarkAtDefaultSize() async throws {
    try await audit(.alertsSilences, at: .standard, dark: true)
  }
  @MainActor func testAlertsSilencesInDarkAtAX5() async throws {
    try await audit(.alertsSilences, at: .ax5, dark: true)
  }

  @MainActor func testFacetSheetAtDefaultSize() async throws {
    try await audit(.facetSheet, at: .standard)
  }
  @MainActor func testFacetSheetAtAX5() async throws {
    try await audit(.facetSheet, at: .ax5)
  }
  @MainActor func testFacetSheetInDarkAtDefaultSize() async throws {
    try await audit(.facetSheet, at: .standard, dark: true)
  }
  @MainActor func testFacetSheetInDarkAtAX5() async throws {
    try await audit(.facetSheet, at: .ax5, dark: true)
  }

  @MainActor func testAlertDetailActiveAtDefaultSize() async throws {
    try await audit(.alertDetailActive, at: .standard)
  }
  @MainActor func testAlertDetailActiveAtAX5() async throws {
    try await audit(.alertDetailActive, at: .ax5)
  }
  @MainActor func testAlertDetailActiveInDarkAtDefaultSize() async throws {
    try await audit(.alertDetailActive, at: .standard, dark: true)
  }
  @MainActor func testAlertDetailActiveInDarkAtAX5() async throws {
    try await audit(.alertDetailActive, at: .ax5, dark: true)
  }

  @MainActor func testAlertDetailNoLongerActiveAtDefaultSize() async throws {
    try await audit(.alertDetailNoLongerActive, at: .standard)
  }
  @MainActor func testAlertDetailNoLongerActiveAtAX5() async throws {
    try await audit(.alertDetailNoLongerActive, at: .ax5)
  }
  @MainActor func testAlertDetailNoLongerActiveInDarkAtDefaultSize() async throws {
    try await audit(.alertDetailNoLongerActive, at: .standard, dark: true)
  }
  @MainActor func testAlertDetailNoLongerActiveInDarkAtAX5() async throws {
    try await audit(.alertDetailNoLongerActive, at: .ax5, dark: true)
  }

  @MainActor func testEstateInventoryAtDefaultSize() async throws {
    try await audit(.estateInventory, at: .standard)
  }
  @MainActor func testEstateInventoryAtAX5() async throws {
    try await audit(.estateInventory, at: .ax5)
  }
  @MainActor func testEstateInventoryInDarkAtDefaultSize() async throws {
    try await audit(.estateInventory, at: .standard, dark: true)
  }
  @MainActor func testEstateInventoryInDarkAtAX5() async throws {
    try await audit(.estateInventory, at: .ax5, dark: true)
  }

  @MainActor func testEstateCoverageAtDefaultSize() async throws {
    try await audit(.estateCoverage, at: .standard)
  }
  @MainActor func testEstateCoverageAtAX5() async throws {
    try await audit(.estateCoverage, at: .ax5)
  }
  @MainActor func testEstateCoverageInDarkAtDefaultSize() async throws {
    try await audit(.estateCoverage, at: .standard, dark: true)
  }
  @MainActor func testEstateCoverageInDarkAtAX5() async throws {
    try await audit(.estateCoverage, at: .ax5, dark: true)
  }

  @MainActor func testEstateFindingsAtDefaultSize() async throws {
    try await audit(.estateFindings, at: .standard)
  }
  @MainActor func testEstateFindingsAtAX5() async throws {
    try await audit(.estateFindings, at: .ax5)
  }
  @MainActor func testEstateFindingsInDarkAtDefaultSize() async throws {
    try await audit(.estateFindings, at: .standard, dark: true)
  }
  @MainActor func testEstateFindingsInDarkAtAX5() async throws {
    try await audit(.estateFindings, at: .ax5, dark: true)
  }

  @MainActor func testTimelineAtDefaultSize() async throws {
    try await audit(.timeline, at: .standard)
  }
  @MainActor func testTimelineAtAX5() async throws {
    try await audit(.timeline, at: .ax5)
  }
  @MainActor func testTimelineInDarkAtDefaultSize() async throws {
    try await audit(.timeline, at: .standard, dark: true)
  }
  @MainActor func testTimelineInDarkAtAX5() async throws {
    try await audit(.timeline, at: .ax5, dark: true)
  }

  @MainActor func testTimelinePausedAtDefaultSize() async throws {
    try await audit(.timelinePaused, at: .standard)
  }
  @MainActor func testTimelinePausedAtAX5() async throws {
    try await audit(.timelinePaused, at: .ax5)
  }
  @MainActor func testTimelinePausedInDarkAtDefaultSize() async throws {
    try await audit(.timelinePaused, at: .standard, dark: true)
  }
  @MainActor func testTimelinePausedInDarkAtAX5() async throws {
    try await audit(.timelinePaused, at: .ax5, dark: true)
  }

  @MainActor func testTargetDetailHostAtDefaultSize() async throws {
    try await audit(.targetDetailHost, at: .standard)
  }
  @MainActor func testTargetDetailHostAtAX5() async throws {
    try await audit(.targetDetailHost, at: .ax5)
  }
  @MainActor func testTargetDetailHostInDarkAtDefaultSize() async throws {
    try await audit(.targetDetailHost, at: .standard, dark: true)
  }
  @MainActor func testTargetDetailHostInDarkAtAX5() async throws {
    try await audit(.targetDetailHost, at: .ax5, dark: true)
  }

  @MainActor func testTargetDetailServiceAtDefaultSize() async throws {
    try await audit(.targetDetailService, at: .standard)
  }
  @MainActor func testTargetDetailServiceAtAX5() async throws {
    try await audit(.targetDetailService, at: .ax5)
  }
  @MainActor func testTargetDetailServiceInDarkAtDefaultSize() async throws {
    try await audit(.targetDetailService, at: .standard, dark: true)
  }
  @MainActor func testTargetDetailServiceInDarkAtAX5() async throws {
    try await audit(.targetDetailService, at: .ax5, dark: true)
  }

  @MainActor func testTargetDetailNotInEstateAtDefaultSize() async throws {
    try await audit(.targetDetailNotInEstate, at: .standard)
  }
  @MainActor func testTargetDetailNotInEstateAtAX5() async throws {
    try await audit(.targetDetailNotInEstate, at: .ax5)
  }
  @MainActor func testTargetDetailNotInEstateInDarkAtDefaultSize() async throws {
    try await audit(.targetDetailNotInEstate, at: .standard, dark: true)
  }
  @MainActor func testTargetDetailNotInEstateInDarkAtAX5() async throws {
    try await audit(.targetDetailNotInEstate, at: .ax5, dark: true)
  }

  @MainActor func testChartFailureAtDefaultSize() async throws {
    try await audit(.chartFailure, at: .standard)
  }
  @MainActor func testChartFailureAtAX5() async throws {
    try await audit(.chartFailure, at: .ax5)
  }
  @MainActor func testChartFailureInDarkAtDefaultSize() async throws {
    try await audit(.chartFailure, at: .standard, dark: true)
  }
  @MainActor func testChartFailureInDarkAtAX5() async throws {
    try await audit(.chartFailure, at: .ax5, dark: true)
  }

  @MainActor func testDiagnosticsReadFailuresAtDefaultSize() async throws {
    try await audit(.diagnosticsReadFailures, at: .standard)
  }
  @MainActor func testDiagnosticsReadFailuresAtAX5() async throws {
    try await audit(.diagnosticsReadFailures, at: .ax5)
  }
  @MainActor func testDiagnosticsReadFailuresInDarkAtDefaultSize() async throws {
    try await audit(.diagnosticsReadFailures, at: .standard, dark: true)
  }
  @MainActor func testDiagnosticsReadFailuresInDarkAtAX5() async throws {
    try await audit(.diagnosticsReadFailures, at: .ax5, dark: true)
  }
  // MARK: Notifications (Settings side)

  // Settings › Notifications in each state, the old-server warning, the removed notice and the Diagnostics group,
  // each case one launch against push-capable mocks (see `NotificationsScreens`).

  @MainActor func testNotificationsOnAtDefaultSize() async throws {
    try await audit(.notificationsOn, at: .standard)
  }
  @MainActor func testNotificationsOnAtAX5() async throws {
    try await audit(.notificationsOn, at: .ax5)
  }
  @MainActor func testNotificationsOnInDarkAtDefaultSize() async throws {
    try await audit(.notificationsOn, at: .standard, dark: true)
  }
  @MainActor func testNotificationsOnInDarkAtAX5() async throws {
    try await audit(.notificationsOn, at: .ax5, dark: true)
  }

  @MainActor func testNotificationsOffAtDefaultSize() async throws {
    try await audit(.notificationsOff, at: .standard)
  }
  @MainActor func testNotificationsOffAtAX5() async throws {
    try await audit(.notificationsOff, at: .ax5)
  }

  @MainActor func testNotificationsNeedsPermissionAtDefaultSize() async throws {
    try await audit(.notificationsNeedsPermission, at: .standard)
  }
  @MainActor func testNotificationsNeedsPermissionAtAX5() async throws {
    try await audit(.notificationsNeedsPermission, at: .ax5)
  }
  @MainActor func testNotificationsNeedsPermissionInDarkAtDefaultSize() async throws {
    try await audit(.notificationsNeedsPermission, at: .standard, dark: true)
  }
  @MainActor func testNotificationsNeedsPermissionInDarkAtAX5() async throws {
    try await audit(.notificationsNeedsPermission, at: .ax5, dark: true)
  }

  /// The six seeded problem and transitional statuses, each at the default size and at AX5, light only (tone
  /// contrast in dark is pinned by the tone tests). Eleven launches in one method: setting up is audited at the
  /// default size only. It lasts only while the first registration is in flight, and that ends at the client's
  /// 10 s write timeout (the mock holds the request past it), which an AX5 launch does not beat to Settings; after it
  /// the status is registration failed, audited below in its own right.
  @MainActor
  func testNotificationStatusesAudit() async throws {
    executionTimeAllowance = 900
    let screens: [Screen] = [.notificationsPendingSync, .notificationsRefreshOverdue, .notificationsUnavailable,
                             .notificationsRegistrationFailed, .notificationsSettingUp, .notificationsRemoved]
    for screen in screens {
      let sizes: [LaunchConfiguration.ContentSize] = screen == .notificationsSettingUp ? [.standard] : [.standard, .ax5]
      for size in sizes {
        try await audit(screen, at: size)
      }
    }
  }

  @MainActor func testNotificationsWarningAtAX5() async throws {
    try await audit(.notificationsWarning, at: .ax5)
  }
  @MainActor func testNotificationsWarningInDarkAtAX5() async throws {
    try await audit(.notificationsWarning, at: .ax5, dark: true)
  }

  @MainActor func testRemovedNoticeAtDefaultSize() async throws {
    try await audit(.removedNotice, at: .standard)
  }
  @MainActor func testRemovedNoticeAtAX5() async throws {
    try await audit(.removedNotice, at: .ax5)
  }
  @MainActor func testRemovedNoticeInDarkAtDefaultSize() async throws {
    try await audit(.removedNotice, at: .standard, dark: true)
  }
  @MainActor func testRemovedNoticeInDarkAtAX5() async throws {
    try await audit(.removedNotice, at: .ax5, dark: true)
  }

  @MainActor func testNotificationsDiagnosticsAtDefaultSize() async throws {
    try await audit(.notificationsDiagnostics, at: .standard)
  }
  @MainActor func testNotificationsDiagnosticsAtAX5() async throws {
    try await audit(.notificationsDiagnostics, at: .ax5)
  }

  // MARK: Notifications (sheets)

  // The pairing confirmations, the permission guidance, the pairing results and the payload-only sheets, each case
  // one launch (see `NotificationsScreens.open(_:in:contentSize:)` for how each is reached).


  @MainActor func testEnableSheetAtDefaultSize() async throws {
    try await audit(.enableSheet, at: .standard)
  }
  @MainActor func testEnableSheetAtAX5() async throws {
    try await audit(.enableSheet, at: .ax5)
  }
  @MainActor func testEnableSheetInDarkAtDefaultSize() async throws {
    try await audit(.enableSheet, at: .standard, dark: true)
  }
  @MainActor func testEnableSheetInDarkAtAX5() async throws {
    try await audit(.enableSheet, at: .ax5, dark: true)
  }

  @MainActor func testMoveSheetAtDefaultSize() async throws {
    try await audit(.moveSheet, at: .standard)
  }
  @MainActor func testMoveSheetAtAX5() async throws {
    try await audit(.moveSheet, at: .ax5)
  }
  @MainActor func testMoveSheetInDarkAtDefaultSize() async throws {
    try await audit(.moveSheet, at: .standard, dark: true)
  }
  @MainActor func testMoveSheetInDarkAtAX5() async throws {
    try await audit(.moveSheet, at: .ax5, dark: true)
  }

  @MainActor func testRepairSheetAtDefaultSize() async throws {
    try await audit(.repairSheet, at: .standard)
  }
  @MainActor func testRepairSheetAtAX5() async throws {
    try await audit(.repairSheet, at: .ax5)
  }
  @MainActor func testRepairSheetInDarkAtDefaultSize() async throws {
    try await audit(.repairSheet, at: .standard, dark: true)
  }
  @MainActor func testRepairSheetInDarkAtAX5() async throws {
    try await audit(.repairSheet, at: .ax5, dark: true)
  }

  @MainActor func testPermissionGuidanceAtAX5() async throws {
    try await audit(.permissionGuidance, at: .ax5)
  }
  @MainActor func testPermissionGuidanceInDarkAtAX5() async throws {
    try await audit(.permissionGuidance, at: .ax5, dark: true)
  }

  @MainActor func testPairingResultTimedOutAtAX5() async throws {
    try await audit(.pairingResultTimedOut, at: .ax5)
  }
  @MainActor func testPairingResultTimedOutInDarkAtAX5() async throws {
    try await audit(.pairingResultTimedOut, at: .ax5, dark: true)
  }

  @MainActor func testPairingResultServerRemovedAtAX5() async throws {
    try await audit(.pairingResultServerRemoved, at: .ax5)
  }

  @MainActor func testPairingResultNotReadyAtAX5() async throws {
    try await audit(.pairingResultNotReady, at: .ax5)
  }

  @MainActor func testPairingResultNotRegisteredAtAX5() async throws {
    try await audit(.pairingResultNotRegistered, at: .ax5)
  }
  @MainActor func testPairingResultNotRegisteredInDarkAtAX5() async throws {
    try await audit(.pairingResultNotRegistered, at: .ax5, dark: true)
  }

  @MainActor func testPairingResultOldServerWarningAtAX5() async throws {
    try await audit(.pairingResultOldServerWarning, at: .ax5)
  }
  @MainActor func testPairingResultOldServerWarningInDarkAtAX5() async throws {
    try await audit(.pairingResultOldServerWarning, at: .ax5, dark: true)
  }

  @MainActor func testPayloadOnlyUnreachableAtDefaultSize() async throws {
    try await audit(.payloadOnlyUnreachable, at: .standard)
  }
  @MainActor func testPayloadOnlyUnreachableAtAX5() async throws {
    try await audit(.payloadOnlyUnreachable, at: .ax5)
  }
  @MainActor func testPayloadOnlyUnreachableInDarkAtDefaultSize() async throws {
    try await audit(.payloadOnlyUnreachable, at: .standard, dark: true)
  }
  @MainActor func testPayloadOnlyUnreachableInDarkAtAX5() async throws {
    try await audit(.payloadOnlyUnreachable, at: .ax5, dark: true)
  }

  @MainActor func testPayloadOnlyNoLongerConnectedAtDefaultSize() async throws {
    try await audit(.payloadOnlyNoLongerConnected, at: .standard)
  }
  @MainActor func testPayloadOnlyNoLongerConnectedAtAX5() async throws {
    try await audit(.payloadOnlyNoLongerConnected, at: .ax5)
  }
  @MainActor func testPayloadOnlyNoLongerConnectedInDarkAtDefaultSize() async throws {
    try await audit(.payloadOnlyNoLongerConnected, at: .standard, dark: true)
  }
  @MainActor func testPayloadOnlyNoLongerConnectedInDarkAtAX5() async throws {
    try await audit(.payloadOnlyNoLongerConnected, at: .ax5, dark: true)
  }

  // MARK: Steps

  enum Screen: CaseIterable {
    case onboarding, manualEntry, confirmSheet, switcher, banner, settings, diagnostics
    case overview, alertsFiring, alertsCatalog, alertsSilences, facetSheet, alertDetailActive, alertDetailNoLongerActive
    case estateInventory, estateCoverage, estateFindings, timeline, timelinePaused
    case targetDetailHost, targetDetailService, targetDetailNotInEstate, chartFailure, diagnosticsReadFailures
    case notificationsOn, notificationsOff, notificationsNeedsPermission, notificationsSettingUp
    case notificationsPendingSync, notificationsRefreshOverdue, notificationsUnavailable, notificationsRemoved
    case notificationsRegistrationFailed, notificationsWarning, removedNotice, notificationsDiagnostics
    case enableSheet, moveSheet, repairSheet, permissionGuidance, pairingResultTimedOut, pairingResultServerRemoved
    case pairingResultNotReady, pairingResultNotRegistered, pairingResultOldServerWarning
    case payloadOnlyUnreachable, payloadOnlyNoLongerConnected

    var name: String {
      switch self {
      case .onboarding: "onboarding"
      case .manualEntry: "manual entry"
      case .confirmSheet: "confirm sheet"
      case .switcher: "switcher"
      case .banner: "banner"
      case .settings: "settings"
      case .diagnostics: "diagnostics"
      case .overview: "overview"
      case .alertsFiring: "alerts firing"
      case .alertsCatalog: "alerts catalog"
      case .alertsSilences: "alerts silences"
      case .facetSheet: "facet sheet"
      case .alertDetailActive: "alert detail active"
      case .alertDetailNoLongerActive: "alert detail no longer active"
      case .estateInventory: "estate inventory"
      case .estateCoverage: "estate coverage"
      case .estateFindings: "estate findings"
      case .timeline: "timeline"
      case .timelinePaused: "timeline paused"
      case .targetDetailHost: "target detail host"
      case .targetDetailService: "target detail service"
      case .targetDetailNotInEstate: "target detail not in estate"
      case .chartFailure: "chart failure"
      case .diagnosticsReadFailures: "diagnostics read failures"
      case .notificationsOn: "notifications on"
      case .notificationsOff: "notifications off"
      case .notificationsNeedsPermission: "notifications needs permission"
      case .notificationsSettingUp: "notifications setting up"
      case .notificationsPendingSync: "notifications pending sync"
      case .notificationsRefreshOverdue: "notifications refresh overdue"
      case .notificationsUnavailable: "notifications unavailable"
      case .notificationsRemoved: "notifications removed"
      case .notificationsRegistrationFailed: "notifications registration failed"
      case .notificationsWarning: "notifications warning"
      case .removedNotice: "removed notice"
      case .notificationsDiagnostics: "notifications diagnostics"
      case .enableSheet: "enable sheet"
      case .moveSheet: "move sheet"
      case .repairSheet: "repair sheet"
      case .permissionGuidance: "permission guidance"
      case .pairingResultTimedOut: "pairing result timed out"
      case .pairingResultServerRemoved: "pairing result server removed"
      case .pairingResultNotReady: "pairing result not ready"
      case .pairingResultNotRegistered: "pairing result not registered"
      case .pairingResultOldServerWarning: "pairing result old server warning"
      case .payloadOnlyUnreachable: "payload only unreachable"
      case .payloadOnlyNoLongerConnected: "payload only no longer connected"
      }
    }

    /// The notification state a notification screen launches into (`NotificationsScreens`), or `nil`.
    var notificationsState: NotificationsScreens.State? {
      switch self {
      case .notificationsOn: .on
      case .notificationsOff: .off
      case .notificationsNeedsPermission: .needsPermission
      case .notificationsSettingUp: .settingUp
      case .notificationsPendingSync: .preferencesPendingSync
      case .notificationsRefreshOverdue: .refreshOverdue
      case .notificationsUnavailable: .unavailableOnServer
      case .notificationsRemoved: .removedByServer
      case .notificationsRegistrationFailed: .registrationFailed
      case .notificationsWarning: .warning
      case .removedNotice: .removedNotice
      case .notificationsDiagnostics: .diagnostics
      default: nil
      }
    }

    /// The pairing or payload-only sheet a notification sheet screen launches into (`NotificationsScreens`), or
    /// `nil`.
    var notificationsSheet: NotificationsScreens.Sheet? {
      switch self {
      case .enableSheet: .enable
      case .moveSheet: .move
      case .repairSheet: .repair
      case .permissionGuidance: .permissionGuidance
      case .pairingResultTimedOut: .resultTimedOut
      case .pairingResultServerRemoved: .resultServerRemoved
      case .pairingResultNotReady: .resultNotReady
      case .pairingResultNotRegistered: .resultNotRegistered
      case .pairingResultOldServerWarning: .resultOldServerWarning
      case .payloadOnlyUnreachable: .payloadOnlyUnreachable
      case .payloadOnlyNoLongerConnected: .payloadOnlyNoLongerConnected
      default: nil
      }
    }

    /// For screens presented as a sheet, the sheet text known to show the iOS sheet-audit artifact.
    var sheetText: AuditAllowlist.SheetText? {
      switch self {
      case .confirmSheet: .confirmSheet
      case .switcher: .switcher
      case .pairingResultTimedOut, .pairingResultServerRemoved, .pairingResultNotReady, .pairingResultNotRegistered,
           .pairingResultOldServerWarning: .pairingResult
      case .permissionGuidance: .permissionGuidance
      case .payloadOnlyUnreachable, .payloadOnlyNoLongerConnected: .payloadOnly
      default: nil
      }
    }

    /// The audit types for which this screen shows element-less issues from content under the tab bar (see
    /// `AuditAllowlist.underTabBar`). Every other screen gets no element-less exemption.
    var elementlessUnderTabBar: XCUIAccessibilityAuditType {
      switch self {
      case .onboarding, .manualEntry, .confirmSheet, .switcher, .banner, .facetSheet: []
      // Notification sheets cover the tab bar; nothing of theirs is under it.
      case .enableSheet, .moveSheet, .repairSheet, .permissionGuidance, .pairingResultTimedOut,
           .pairingResultServerRemoved, .pairingResultNotReady, .pairingResultNotRegistered,
           .pairingResultOldServerWarning, .payloadOnlyUnreachable, .payloadOnlyNoLongerConnected: []
      case .diagnostics: .textClipped
      // Scrolled to the Notifications section: the tall AX5 rows show both kinds under the tab bar.
      case .notificationsOn, .notificationsOff, .notificationsNeedsPermission, .notificationsSettingUp,
           .notificationsPendingSync, .notificationsRefreshOverdue, .notificationsUnavailable, .notificationsRemoved,
           .notificationsRegistrationFailed, .notificationsWarning, .notificationsDiagnostics:
        AuditAllowlist.underTabBar
      case .diagnosticsReadFailures: AuditAllowlist.underTabBar
      // Details and the Estate tabs: their tall AX5 rows show both kinds under the tab bar.
      case .alertDetailActive, .alertDetailNoLongerActive, .targetDetailHost, .targetDetailService,
           .targetDetailNotInEstate, .chartFailure, .estateInventory, .estateCoverage, .estateFindings:
        AuditAllowlist.underTabBar
      default: .contrast
      }
    }

    /// A monitoring screen: its status text is checked for colour words.
    var isMonitoring: Bool {
      switch self {
      case .onboarding, .manualEntry, .confirmSheet, .switcher, .banner, .settings, .diagnostics: false
      default: notificationsState == nil && notificationsSheet == nil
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

  /// The shell's screens in an order one launch can walk: the monitoring tab roots first, then Settings and
  /// Diagnostics (pushed from Settings) last.
  private static let shellWalk: [Screen] = [
    .overview, .alertsFiring, .estateInventory, .timeline, .settings, .diagnostics,
  ]

  /// Opens `screen` in a fresh launch at `contentSize`, in light or (when `dark`) dark, and audits it.
  @MainActor
  private func audit(_ screen: Screen, at contentSize: LaunchConfiguration.ContentSize, dark: Bool = false)
    async throws {
    // Set the appearance either way, so a light case never audits a simulator left in dark.
    useAppearance(dark ? .dark : .light)
    let app = try await open(screen, at: contentSize)
    try audit(app, name: dark ? "dark \(screen.name)" : screen.name, contentSize: contentSize,
              sheetText: screen.sheetText, elementlessUnderTabBar: screen.elementlessUnderTabBar,
              contentScrolledUnderChrome: screen.notificationsState != nil)
  }

  /// Launches live in dark at `contentSize` and audits every shell screen in turn.
  @MainActor
  private func auditShellInDark(at contentSize: LaunchConfiguration.ContentSize) async throws {
    useAppearance(.dark)
    let app = try await open(.overview, at: contentSize)
    for screen in Self.shellWalk {
      try await show(screen, in: app)
      try audit(app, name: "dark \(screen.name)", contentSize: contentSize,
                elementlessUnderTabBar: screen.elementlessUnderTabBar)
    }
  }

  /// Switches the simulator to `appearance` until tear-down restores the previous appearance.
  @MainActor
  private func useAppearance(_ appearance: XCUIDevice.Appearance) {
    if appearanceBefore == nil { appearanceBefore = XCUIDevice.shared.appearance }
    XCUIDevice.shared.appearance = appearance
  }

  /// Launches at `contentSize` and brings `screen` to the front. First-run screens launch with no saved server; the
  /// others launch live against a mock (the banner with a forced unreachable state), with the mock prepared for the
  /// screen's state first.
  @MainActor
  private func open(_ screen: Screen, at contentSize: LaunchConfiguration.ContentSize) async throws -> XCUIApplication {
    var configuration = LaunchConfiguration()
    configuration.contentSize = contentSize
    if screen.isFirstRun {
      let app = AppLauncher.launch(configuration)
      XCTAssertTrue(app.element(Identifiers.onboardingRoot).waitForExistence(timeout: 10), "onboarding is not shown")
      try await show(screen, in: app)
      return app
    }

    if let state = screen.notificationsState {
      return try await NotificationsScreens.open(state, in: self, contentSize: contentSize).0
    }
    if let sheet = screen.notificationsSheet {
      let app = try await NotificationsScreens.open(sheet, in: self, contentSize: contentSize).0
      XCTAssertTrue(app.element(sheet.rootIdentifier).waitForExistence(timeout: 5),
                    "\(sheet.rootIdentifier) is not shown")
      return app
    }

    let harness = try await MockHarness.start(self)
    switch screen {
    case .chartFailure, .diagnosticsReadFailures:
      try await harness.select(scenario: "error-source-unavailable", for: MonitoringScreens.cpuHistory)
    default:
      break
    }
    configuration.mockServers = [harness.primary.baseURL]
    if case .banner = screen { configuration.stateOverride = "unreachable" }
    let app = AppLauncher.launch(configuration)
    let chrome = app.element(Identifiers.chromeServer)
    XCTAssertTrue(chrome.waitForExistence(timeout: 15), "the chrome is missing")
    var expected = StateText.live
    if case .banner = screen { expected = StateText.unreachable }
    try await expectAttribute(chrome, NSPredicate(format: "label CONTAINS %@", expected), timeout: 15,
                              description: "contain '\(expected)'")
    try await show(screen, in: app)
    return app
  }

  /// Brings `screen` to the front of a running app that shows onboarding (first-run screens) or the shell.
  @MainActor
  private func show(_ screen: Screen, in app: XCUIApplication) async throws {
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
    case .overview: try MonitoringScreens.overview(app)
    case .alertsFiring: try MonitoringScreens.alerts(app, tab: "Firing", list: Identifiers.alertsFiringList)
    case .alertsCatalog: try MonitoringScreens.alerts(app, tab: "Catalog", list: Identifiers.alertsCatalogList)
    case .alertsSilences: try MonitoringScreens.alerts(app, tab: "Silences", list: Identifiers.alertsSilencesList)
    case .facetSheet: try await MonitoringScreens.facetSheet(app)
    case .alertDetailActive: try MonitoringScreens.alertDetail(app, fingerprint: MonitoringScreens.hostDown)
    case .alertDetailNoLongerActive: try MonitoringScreens.alertDetailNoLongerActive(app)
    case .estateInventory: try MonitoringScreens.estate(app, tab: "Inventory")
    case .estateCoverage: try MonitoringScreens.estate(app, tab: "Coverage")
    case .estateFindings: try MonitoringScreens.estate(app, tab: "Findings")
    case .timeline: try MonitoringScreens.timeline(app)
    case .timelinePaused: try MonitoringScreens.timelinePaused(app)
    case .targetDetailHost: try MonitoringScreens.target(app, kind: "host", id: MonitoringScreens.host001)
    case .targetDetailService: try MonitoringScreens.target(app, kind: "service", id: MonitoringScreens.web001)
    case .targetDetailNotInEstate: try MonitoringScreens.targetNotInEstate(app)
    case .chartFailure: try MonitoringScreens.chartFailure(app)
    case .diagnosticsReadFailures: try MonitoringScreens.diagnosticsReadFailures(app)
    case .notificationsOn, .notificationsOff, .notificationsNeedsPermission, .notificationsSettingUp,
         .notificationsPendingSync, .notificationsRefreshOverdue, .notificationsUnavailable, .notificationsRemoved,
         .notificationsRegistrationFailed, .notificationsWarning, .removedNotice, .notificationsDiagnostics,
         .enableSheet, .moveSheet, .repairSheet, .permissionGuidance, .pairingResultTimedOut,
         .pairingResultServerRemoved, .pairingResultNotReady, .pairingResultNotRegistered,
         .pairingResultOldServerWarning, .payloadOnlyUnreachable, .payloadOnlyNoLongerConnected:
      // `NotificationsScreens.open` launches into the state or sheet and navigates; nothing more to show.
      break
    }
    if screen.isMonitoring { Self.expectNoColourWords(app, screen: screen.name) }
  }

  /// Fails when any label or value on screen (the chrome's state text and every status label) names a colour: each
  /// status is shown with an icon and a word for its state, never a colour name.
  @MainActor
  private static func expectNoColourWords(_ app: XCUIApplication, screen: String, file: StaticString = #filePath,
                                          line: UInt = #line) {
    let colourWords: Set<Substring> = ["green", "red", "yellow", "orange", "amber", "blue", "grey", "gray"]
    let lines = app.debugDescription.split(separator: "\n").filter { $0.contains("label: '") || $0.contains("value: ") }
    let named = lines.filter { line in
      !colourWords.isDisjoint(with: line.lowercased().split { !$0.isLetter }.map { Substring($0) })
    }
    XCTAssertTrue(named.isEmpty, "the \(screen) screen names a colour:\n" + named.joined(separator: "\n"),
                  file: file, line: line)
  }

  /// Audits the current screen and fails with every issue the allowlist does not cover.
  @MainActor
  private func audit(_ app: XCUIApplication, name: String, contentSize: LaunchConfiguration.ContentSize,
                     sheetText: AuditAllowlist.SheetText? = nil,
                     elementlessUnderTabBar: XCUIAccessibilityAuditType = [],
                     contentScrolledUnderChrome: Bool = false, file: StaticString = #filePath,
                     line: UInt = #line) throws {
    var types = XCUIAccessibilityAuditType.all.subtracting(.dynamicType)
    if contentSize == .standard { types.subtract(.textClipped) }
    let tabBar = app.tabBars.firstMatch
    let tabBarFrame = tabBar.exists ? tabBar.frame : nil
    // Screen content (not the tab bar's own labels) that lies partly under the tab bar: text, or a combined element
    // (a status label or row) whose text the hierarchy exposes only as the element's label.
    let contentUnderTabBar = tabBarFrame.map { bar in
      let partlyUnder: (XCUIElement) -> Bool = { $0.frame.intersects(bar) && !bar.contains($0.frame) }
      return app.staticTexts.allElementsBoundByIndex.contains(where: partlyUnder)
        || app.otherElements.matching(NSPredicate(format: "label != ''")).allElementsBoundByIndex
          .contains(where: partlyUnder)
    } ?? false
    // The top of the screen that covers scrolled content: the navigation bar and, on a screen scrolled down to a
    // section (Settings › Notifications), the shell chrome above the list. The chrome is counted only there, so every
    // other screen still audits the chrome's own server name and badge.
    let navigationBar = app.navigationBars.firstMatch
    let navigationBarFrame = navigationBar.exists ? navigationBar.frame : nil
    // The audit scrolls the list as it goes, so the chrome may be fully expanded when an issue is found even if it is
    // collapsed now: the expanded chrome's bottom edge, measured on the Overview, bounds what it can cover.
    let chromeBottom = contentScrolledUnderChrome ? NotificationsScreens.chromeHeight : nil
    // A notice banner overlays the top of every screen while it shows.
    let banner = app.descendants(matching: .any)[Identifiers.noticeBanner].firstMatch
    let bannerFrame = banner.exists ? banner.frame : nil
    let topCoverBottom = [navigationBarFrame?.maxY, chromeBottom, bannerFrame?.maxY].compactMap { $0 }.max()
    // The covers' own items (the bar's title and buttons, the banner's text and Dismiss), which are still audited.
    let topBarItemFrames = [navigationBar, banner].filter(\.exists)
      .flatMap { [$0] + $0.descendants(matching: .any).allElementsBoundByIndex }.map(\.frame)
    let holders = sheetText.map { $0.holderFrames(in: app) } ?? []
    var found: [String] = []
    var ignoredElementless: [String] = []
    try app.performAccessibilityAudit(for: types) { issue in
      if AuditAllowlist.ignores(issue, tabBarFrame: tabBarFrame,
                                topBarItemFrames: topBarItemFrames,
                                topCoverBottom: topCoverBottom,
                                elementlessUnderTabBar: contentUnderTabBar ? elementlessUnderTabBar : [],
                                sheetText: sheetText, sheetTextHolders: holders) {
        if issue.element == nil {
          ignoredElementless.append("[\(issue.auditType.rawValue)] \(issue.compactDescription): \(issue.detailedDescription)")
        }
        return true
      }
      let element = issue.element.map {
        "type \($0.elementType.rawValue) id='\($0.identifier)' label='\($0.label)' frame=\($0.frame)"
      }
      found.append("[\(issue.auditType.rawValue)] \(issue.compactDescription): \(issue.detailedDescription) — "
                   + (element ?? "no element"))
      return true
    }
    // An accepted element-less issue has no frame to check, so the accepted list is kept with the screenshot for
    // human review.
    if !ignoredElementless.isEmpty {
      let list = XCTAttachment(string: ignoredElementless.joined(separator: "\n"))
      list.name = "audit-\(name)-accepted-elementless"
      list.lifetime = .keepAlways
      add(list)
    }
    // A sheet's artifact texts are accepted (see `AuditAllowlist.SheetText`), so its screenshot is always kept for
    // the human review that judges truncation.
    if !found.isEmpty || sheetText != nil || !ignoredElementless.isEmpty {
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = "audit-\(name)"
      shot.lifetime = .keepAlways
      add(shot)
    }
    let bars = "navigation bar \(navigationBarFrame.map { "\($0)" } ?? "none"), top cover ends at "
      + "\(topCoverBottom.map { "\($0)" } ?? "none"), tab bar \(tabBarFrame.map { "\($0)" } ?? "none")"
    XCTAssertTrue(found.isEmpty, "\(name): \(found.count) audit issue(s) (\(bars)):\n" + found.joined(separator: "\n"),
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
    ("payloadOnly.done", .contrast,
     "Notifications payload-only sheet: the system toolbar Done button, drawn like `switcher.done` on translucent "
     + "glass in the primary label colour; the audit samples the glass, not the backdrop the text is read against."),
    ("glance.silenceForm.cancel", .contrast,
     "Silence form: the system toolbar Cancel button, drawn like `switcher.done` on translucent glass in the primary "
     + "label colour; the audit samples the glass, not the backdrop the text is read against."),
    ("glance.expire.cancel", .contrast,
     "Expire sheet: the system toolbar Cancel button, drawn like `switcher.done` on translucent glass in the primary "
     + "label colour; the audit samples the glass, not the backdrop the text is read against."),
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
    /// Notifications `Views/PairingResultView.swift`, each text wrapping with no line limit in the scrolling pairing
    /// sheet and reported clipped at AX5 though drawn in full with room below it: the result's cause and the live
    /// notification status (status labels), and the "What to do" heading and step of the next-step group.
    static let pairingResult = SheetText(
      holders: ["pairing.result.cause", "pairing.result.next", "notifications.status.*"], labels: [])
    /// Notifications `Views/PermissionGuidance.swift`: the cause, a status label whose text wraps with no line limit
    /// in the scrolling pairing sheet (reported clipped at AX5 though drawn in full with room below it).
    static let permissionGuidance = SheetText(holders: ["pairing.permission.cause"], labels: [])
    /// Notifications `Views/PayloadOnlySheet.swift`: the attribution status label and the server-written title,
    /// both wrapping with no line limit in the scrolling sheet (reported clipped at AX5 though drawn in full, the
    /// long words hyphenated onto the next line).
    static let payloadOnly = SheetText(holders: ["payloadOnly.label.*", "payloadOnly.title"], labels: [])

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

  /// The system also fades scrolling content in a band just above the floating tab bar (the scroll-edge effect), so
  /// a contrast issue is accepted on an element whose bottom edge lies within this many points above the tab bar.
  /// Clipping is not accepted there: the band dims content but does not cut it off.
  static let scrollEdgeBand: CGFloat = 24

  /// The same holds at the top for a screen scrolled to content further down (Settings › Notifications at AX5): rows
  /// scrolled behind the navigation bar, behind the shell chrome above the list, or behind a notice banner are
  /// covered, faded and cut off at the cover's edge, and the audit reports their text as low contrast or clipped, as
  /// it does under the tab bar. Either is accepted on an element that starts above `topCoverBottom` and is not one
  /// of `topBarItemFrames` (the navigation bar's and the banner's own elements, which are still audited, unless they
  /// run off the top of the screen or past the cover's bottom edge, where nothing of theirs can be sampled: at
  /// accessibility sizes a long banner message scrolls inside the banner, so the hierarchy reports its full frame
  /// running past the banner, and the audit samples the screen below the banner for the hidden part). The caller counts the chrome only on a screen it
  /// scrolls down to a section; content wholly below the cover is never exempt.
  ///
  /// - Parameter elementlessUnderTabBar: the element-less issue types accepted for this screen, or empty when no
  ///   text lies under the tab bar.
  static func ignores(_ issue: XCUIAccessibilityAuditIssue, tabBarFrame: CGRect?, topBarItemFrames: [CGRect] = [],
                      topCoverBottom: CGFloat? = nil,
                      elementlessUnderTabBar: XCUIAccessibilityAuditType = [], sheetText: SheetText? = nil,
                      sheetTextHolders: [CGRect] = []) -> Bool {
    if entries.contains(where: { $0.type == issue.auditType && issue.element?.identifier == $0.identifier }) {
      return true
    }
    if let sheetText, issue.auditType == .textClipped, let element = issue.element, element.exists,
       element.elementType == .staticText, sheetText.covers(element, holderFrames: sheetTextHolders) {
      return true
    }
    if underTabBar.contains(issue.auditType), let topCoverBottom, let element = issue.element, element.exists,
       element.frame.minY < topCoverBottom,
       element.frame.minY < 0 || element.frame.maxY > topCoverBottom || !topBarItemFrames.contains(element.frame) {
      return true
    }
    guard underTabBar.contains(issue.auditType), let tabBarFrame else { return false }
    guard let element = issue.element, element.exists else {
      return underTabBar.intersection(elementlessUnderTabBar).contains(issue.auditType)
    }
    if issue.auditType == .contrast, element.frame.maxY >= tabBarFrame.minY - scrollEdgeBand,
       element.frame.minY < tabBarFrame.minY {
      return true
    }
    return element.frame.intersects(tabBarFrame)
  }
}
