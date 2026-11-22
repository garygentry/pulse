import ConnectionStore
import Foundation

/// AppShell's resource bundle, for code and for tests (`@testable import AppShell`).
enum AppShellResources {
  /// `Bundle.module` of AppShell.
  static var bundle: Bundle { .module }
  /// Bundle description for `LocalizedStringResource`s that cross module boundaries.
  static var strings: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }
  /// The generated pin of the web status maps, read only by `StatusTableParityTests`.
  static var webStatusTablesURL: URL? { Bundle.module.url(forResource: "web-status-tables", withExtension: "json") }
}

/// AppShell display strings. Each member is a direct initialiser call with literal `key`, `defaultValue` and
/// `comment`, so Xcode's string extraction fills `Localizable.xcstrings`.
enum ShellStrings {
  static var targetOK: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.ok", defaultValue: "OK",
                            bundle: AppShellResources.strings,
                            comment: "Target status ok. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetWarning: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.warning", defaultValue: "Warning",
                            bundle: AppShellResources.strings,
                            comment: "Target status warning. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetCritical: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.critical", defaultValue: "Critical",
                            bundle: AppShellResources.strings,
                            comment: "Target status critical. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetUnknown: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.unknown", defaultValue: "Unknown",
                            bundle: AppShellResources.strings,
                            comment: "Target status unknown. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetSuppressed: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.suppressed", defaultValue: "Suppressed",
                            bundle: AppShellResources.strings,
                            comment: "Target status suppressed. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var severityCritical: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.critical", defaultValue: "Critical",
                            bundle: AppShellResources.strings,
                            comment: "Alert severity critical. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityWarning: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.warning", defaultValue: "Warning",
                            bundle: AppShellResources.strings,
                            comment: "Alert severity warning. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityInfo: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.info", defaultValue: "Info",
                            bundle: AppShellResources.strings,
                            comment: "Alert severity info. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityUnknown: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.unknown", defaultValue: "Unknown",
                            bundle: AppShellResources.strings,
                            comment: "Unrecognised alert severity. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var alertSuppressed: LocalizedStringResource {
    LocalizedStringResource("status.alertState.suppressed", defaultValue: "Suppressed",
                            bundle: AppShellResources.strings,
                            comment: "Alert state: silenced or inhibited. Must equal the web ALERT_STATE label (pinned).")
  }
  static var intervalFailed: LocalizedStringResource {
    LocalizedStringResource("status.alertInterval.failed", defaultValue: "Failed",
                            bundle: AppShellResources.strings,
                            comment: "History interval that failed to evaluate. Must equal the web ALERT_INTERVAL label (pinned).")
  }
  static var availabilityCurrent: LocalizedStringResource {
    LocalizedStringResource("status.availability.current", defaultValue: "Current",
                            bundle: AppShellResources.strings,
                            comment: "Part marker: the data source is current. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var availabilityStale: LocalizedStringResource {
    LocalizedStringResource("status.availability.stale", defaultValue: "Stale",
                            bundle: AppShellResources.strings,
                            comment: "Part marker: the data source is stale. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var availabilityUnavailable: LocalizedStringResource {
    LocalizedStringResource("status.availability.unavailable", defaultValue: "Unavailable",
                            bundle: AppShellResources.strings,
                            comment: "Part marker: the data source is unavailable. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var availabilityNotConfigured: LocalizedStringResource {
    LocalizedStringResource("status.availability.notConfigured", defaultValue: "Not configured",
                            bundle: AppShellResources.strings,
                            comment: "Part marker: the data source is not configured. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var silenceActive: LocalizedStringResource {
    LocalizedStringResource("status.silence.active", defaultValue: "Active",
                            bundle: AppShellResources.strings,
                            comment: "Silence state: the silence is in effect.")
  }
  static var silencePending: LocalizedStringResource {
    LocalizedStringResource("status.silence.pending", defaultValue: "Pending",
                            bundle: AppShellResources.strings,
                            comment: "Silence state: the silence starts in the future.")
  }
  static var silenceExpired: LocalizedStringResource {
    LocalizedStringResource("status.silence.expired", defaultValue: "Expired",
                            bundle: AppShellResources.strings,
                            comment: "Silence state: the silence has ended.")
  }
  static var stateConnecting: LocalizedStringResource {
    LocalizedStringResource("connection.loading", defaultValue: "Connecting",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: first contact with the server is in progress.")
  }
  static var stateStarting: LocalizedStringResource {
    LocalizedStringResource("connection.loading.starting", defaultValue: "Server is starting",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: the server answered but has not published its first cycle.")
  }
  static var stateLive: LocalizedStringResource {
    LocalizedStringResource("connection.live", defaultValue: "Live",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: connected and receiving live updates.")
  }
  static var stateStale: LocalizedStringResource {
    LocalizedStringResource("connection.stale", defaultValue: "Stale",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: the live stream has gone quiet; data shown is the last received.")
  }
  static var stateUnreachable: LocalizedStringResource {
    LocalizedStringResource("connection.unreachable", defaultValue: "Unreachable",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: the server cannot be reached.")
  }
  static var stateCertificate: LocalizedStringResource {
    LocalizedStringResource("connection.certificate", defaultValue: "Certificate not trusted",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: the server's TLS certificate is not trusted by this device.")
  }
  static var stateUnhealthy: LocalizedStringResource {
    LocalizedStringResource("connection.unhealthy", defaultValue: "Server unhealthy",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: the server answered but reported a failure.")
  }
  static var stateIncompatibleUpdateApp: LocalizedStringResource {
    LocalizedStringResource("connection.incompatible.updateApp", defaultValue: "Incompatible: update app",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: the server needs a newer app version.")
  }
  static var stateIncompatibleUpdateServer: LocalizedStringResource {
    LocalizedStringResource("connection.incompatible.updateServer", defaultValue: "Incompatible: update server",
                            bundle: AppShellResources.strings,
                            comment: "Connection state: the server is older than this app supports.")
  }
  static var staleTitle: LocalizedStringResource {
    LocalizedStringResource("banner.stale.title", defaultValue: "Live updates paused",
                            bundle: AppShellResources.strings,
                            comment: "Banner title for the stale connection state.")
  }
  static var staleMessage: LocalizedStringResource {
    LocalizedStringResource("banner.stale.message", defaultValue: "The server has gone quiet. This is the last data received.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message for the stale connection state.")
  }
  static var unreachableTitle: LocalizedStringResource {
    LocalizedStringResource("banner.unreachable.title", defaultValue: "Can't reach the server",
                            bundle: AppShellResources.strings,
                            comment: "Banner title for the unreachable connection state.")
  }
  static var unreachableMessage: LocalizedStringResource {
    LocalizedStringResource("banner.unreachable.message", defaultValue: "This device may not be on the server's private network, or the server may be down. Pulse keeps trying.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message for the unreachable state. Names both causes without claiming which applies.")
  }
  static var certificateTitle: LocalizedStringResource {
    LocalizedStringResource("banner.certificate.title", defaultValue: "Certificate not trusted",
                            bundle: AppShellResources.strings,
                            comment: "Banner title for the certificate-not-trusted state.")
  }
  static var certificateMessage: LocalizedStringResource {
    LocalizedStringResource("banner.certificate.message", defaultValue: "This server's certificate is not trusted by this device. To connect, install the certificate authority that issued it and turn on full trust for it in Settings > General > About > Certificate Trust Settings, or give the server a certificate from an authority this device already trusts.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message for the certificate-not-trusted state. Explains how to fix it; never offers a bypass.")
  }
  static var unhealthyTitle: LocalizedStringResource {
    LocalizedStringResource("banner.unhealthy.title", defaultValue: "Server unhealthy",
                            bundle: AppShellResources.strings,
                            comment: "Banner title for the server-unhealthy state.")
  }
  static var unhealthyBundleNoDetail: LocalizedStringResource {
    LocalizedStringResource("banner.unhealthy.bundle.noDetail", defaultValue: "The estate bundle failed to load.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: the server's estate bundle failed and it gave no reason.")
  }
  static var unhealthyAPINoDetail: LocalizedStringResource {
    LocalizedStringResource("banner.unhealthy.api.noDetail", defaultValue: "The server reported an error.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: the server reported an error without a message.")
  }
  static var unhealthyDecoding: LocalizedStringResource {
    LocalizedStringResource("banner.unhealthy.decoding", defaultValue: "The server sent a response this app could not read. Details are in Diagnostics.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: a server response failed to decode.")
  }
  static var unhealthyNonPulse: LocalizedStringResource {
    LocalizedStringResource("banner.unhealthy.nonPulse", defaultValue: "The server responded with an authentication or non-Pulse page.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: the response was an authentication page or not from Pulse.")
  }
  static var incompatibleTitle: LocalizedStringResource {
    LocalizedStringResource("banner.incompatible.title", defaultValue: "Incompatible version",
                            bundle: AppShellResources.strings,
                            comment: "Banner title for the incompatible state.")
  }
  static var incompatibleUpdateApp: LocalizedStringResource {
    LocalizedStringResource("banner.incompatible.updateApp", defaultValue: "This server needs a newer version of this app. Update the app to connect.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: the app must be updated to use this server.")
  }
  static var incompatibleUpdateServer: LocalizedStringResource {
    LocalizedStringResource("banner.incompatible.updateServer", defaultValue: "This server is older than this app supports. Update the server to connect.",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: the server must be updated to work with this app.")
  }
  static var startingTitle: LocalizedStringResource {
    LocalizedStringResource("banner.starting.title", defaultValue: "Server is starting",
                            bundle: AppShellResources.strings,
                            comment: "Title shown while the server has not published its first cycle.")
  }
  static var startingMessage: LocalizedStringResource {
    LocalizedStringResource("banner.starting.message", defaultValue: "The server hasn't published its first data yet. Pulse keeps trying.",
                            bundle: AppShellResources.strings,
                            comment: "Message shown while the server has not published its first cycle.")
  }
  static var retry: LocalizedStringResource {
    LocalizedStringResource("action.retry", defaultValue: "Retry",
                            bundle: AppShellResources.strings,
                            comment: "Button: check the connection again now.")
  }
  static var retryHint: LocalizedStringResource {
    LocalizedStringResource("action.retry.hint", defaultValue: "Checks the connection again now.",
                            bundle: AppShellResources.strings,
                            comment: "Accessibility hint of the Retry button.")
  }
  static var loading: LocalizedStringResource {
    LocalizedStringResource("state.loading", defaultValue: "Loading",
                            bundle: AppShellResources.strings,
                            comment: "Content is loading.")
  }
  static var emptyTitle: LocalizedStringResource {
    LocalizedStringResource("state.empty.title", defaultValue: "Nothing to show",
                            bundle: AppShellResources.strings,
                            comment: "Empty state title.")
  }
  static var emptyMessage: LocalizedStringResource {
    LocalizedStringResource("state.empty.message", defaultValue: "There's no data here yet.",
                            bundle: AppShellResources.strings,
                            comment: "Empty state message.")
  }
  static var errorTitle: LocalizedStringResource {
    LocalizedStringResource("state.error.title", defaultValue: "Something went wrong",
                            bundle: AppShellResources.strings,
                            comment: "Generic error title, shown only for an unexpected failure.")
  }
  static func unhealthyBundle(_ message: String) -> LocalizedStringResource {
    LocalizedStringResource("banner.unhealthy.bundle", defaultValue: "The estate bundle failed to load: \(message)",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: the estate bundle failed. The argument is the server's own message, shown verbatim.")
  }
  static func unhealthyAPI(_ message: String) -> LocalizedStringResource {
    LocalizedStringResource("banner.unhealthy.api", defaultValue: "The server reported an error: \(message)",
                            bundle: AppShellResources.strings,
                            comment: "Banner message: the server reported an error. The argument is the server's own message, shown verbatim.")
  }
  static func lastUpdated(_ age: String) -> LocalizedStringResource {
    LocalizedStringResource("lastUpdated %@", defaultValue: "Last updated \(age)",
                            bundle: AppShellResources.strings,
                            comment: "Relative age of the last data, e.g. 'Last updated 20 seconds ago'.")
  }

  /// The unhealthy message for `reason`. An empty or whitespace-only server message uses the `noDetail` text.
  static func unhealthyMessage(_ reason: UnhealthyReason) -> LocalizedStringResource {
    switch reason {
    case .bundle(_, let message):
      isBlank(message) ? unhealthyBundleNoDetail : unhealthyBundle(message)
    case .api(_, let message):
      isBlank(message) ? unhealthyAPINoDetail : unhealthyAPI(message)
    case .decoding:
      unhealthyDecoding
    case .nonPulse:
      unhealthyNonPulse
    }
  }

  private static func isBlank(_ text: String) -> Bool {
    text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

// MARK: - Routing

extension ShellStrings {
  static var routeAlertTitle: LocalizedStringResource {
    LocalizedStringResource("route.alert.title", defaultValue: "Couldn't open link",
                            bundle: AppShellResources.strings,
                            comment: "Title of the alert shown when a link can't be opened.")
  }
  static var routeAlertOK: LocalizedStringResource {
    LocalizedStringResource("route.alert.ok", defaultValue: "OK",
                            bundle: AppShellResources.strings,
                            comment: "Button that dismisses the link-failure alert.")
  }
  static var routeMalformed: LocalizedStringResource {
    LocalizedStringResource("route.error.malformed", defaultValue: "This isn't a Pulse link the app understands.",
                            bundle: AppShellResources.strings,
                            comment: "Link-failure message: the link is not a valid Pulse link.")
  }
  static var routeUnknownPath: LocalizedStringResource {
    LocalizedStringResource("route.error.unknownPath", defaultValue: "This link points to a screen this version of Pulse doesn't have. Updating the app may help.",
                            bundle: AppShellResources.strings,
                            comment: "Link-failure message: no screen for the link's path.")
  }
  static var routeUnknownServer: LocalizedStringResource {
    LocalizedStringResource("route.error.unknownServer", defaultValue: "This link names a server that isn't saved in Pulse. Add that server, then open the link again.",
                            bundle: AppShellResources.strings,
                            comment: "Link-failure message: the link names a server that is not saved.")
  }
  static var routeInvalidParameters: LocalizedStringResource {
    LocalizedStringResource("route.error.invalidParameters", defaultValue: "This link is missing information, or has a value Pulse can't use.",
                            bundle: AppShellResources.strings,
                            comment: "Link-failure message: the link's parameters were rejected.")
  }
  static var routeDestinationNotFound: LocalizedStringResource {
    LocalizedStringResource("route.error.destinationNotFound", defaultValue: "What this link points to doesn't exist on this server any more.",
                            bundle: AppShellResources.strings,
                            comment: "Link-failure message: the link's target no longer exists.")
  }
  static var routeSwitchFailed: LocalizedStringResource {
    LocalizedStringResource("route.error.switchFailed", defaultValue: "Pulse couldn't switch to that server. It may have been removed.",
                            bundle: AppShellResources.strings,
                            comment: "Link-failure message: switching to the link's server did not take effect.")
  }
  static var routeLinkRejectedGeneric: LocalizedStringResource {
    LocalizedStringResource("route.error.linkRejected.generic", defaultValue: "This connect link isn't valid.",
                            bundle: AppShellResources.strings,
                            comment: "Fallback message for a connect link that failed validation.")
  }
  static var routeSwitchTitle: LocalizedStringResource {
    LocalizedStringResource("route.switch.title", defaultValue: "Switch server?",
                            bundle: AppShellResources.strings,
                            comment: "Title of the question shown before a link switches the active server.")
  }
  static var routeSwitchConfirm: LocalizedStringResource {
    LocalizedStringResource("route.switch.confirm", defaultValue: "Switch",
                            bundle: AppShellResources.strings,
                            comment: "Button: switch to the link's server and open the link.")
  }
  static var routeSwitchCancel: LocalizedStringResource {
    LocalizedStringResource("route.switch.cancel", defaultValue: "Cancel",
                            bundle: AppShellResources.strings,
                            comment: "Button: keep the current server and do not open the link.")
  }
  static func routeSwitchMessage(nickname: String, address: String) -> LocalizedStringResource {
    LocalizedStringResource("route.switch.message %@ %@", defaultValue: "This link is for “\(nickname)” at \(address). Switch to it to open the link?",
                            bundle: AppShellResources.strings,
                            comment: "Message of the switch question. 1: the saved server's nickname. 2: its address.")
  }
  static func bannerSwitched(nickname: String) -> LocalizedStringResource {
    LocalizedStringResource("banner.switched %@", defaultValue: "Switched to \(nickname)",
                            bundle: AppShellResources.strings,
                            comment: "Transient banner after a link or the switcher changed the active server. The argument is the server's nickname.")
  }
}

// MARK: - Shell

extension ShellStrings {
  static var sectionOverview: LocalizedStringResource {
    LocalizedStringResource("section.overview", defaultValue: "Overview",
                            bundle: AppShellResources.strings,
                            comment: "Tab and navigation title of the Overview section.")
  }
  static var sectionAlerts: LocalizedStringResource {
    LocalizedStringResource("section.alerts", defaultValue: "Alerts",
                            bundle: AppShellResources.strings,
                            comment: "Tab and navigation title of the Alerts section.")
  }
  static var sectionEstate: LocalizedStringResource {
    LocalizedStringResource("section.estate", defaultValue: "Estate",
                            bundle: AppShellResources.strings,
                            comment: "Tab and navigation title of the Estate section.")
  }
  static var sectionTimeline: LocalizedStringResource {
    LocalizedStringResource("section.timeline", defaultValue: "Timeline",
                            bundle: AppShellResources.strings,
                            comment: "Tab and navigation title of the Timeline section.")
  }
  static var sectionSettings: LocalizedStringResource {
    LocalizedStringResource("section.settings", defaultValue: "Settings",
                            bundle: AppShellResources.strings,
                            comment: "Tab and navigation title of the Settings section.")
  }
  static var placeholderAlerts: LocalizedStringResource {
    LocalizedStringResource("placeholder.alerts", defaultValue: "Alerts for this server arrive in a later update.",
                            bundle: AppShellResources.strings,
                            comment: "Placeholder message of the Alerts section.")
  }
  static var placeholderEstate: LocalizedStringResource {
    LocalizedStringResource("placeholder.estate", defaultValue: "The estate view for this server arrives in a later update.",
                            bundle: AppShellResources.strings,
                            comment: "Placeholder message of the Estate section.")
  }
  static var placeholderTimeline: LocalizedStringResource {
    LocalizedStringResource("placeholder.timeline", defaultValue: "The timeline for this server arrives in a later update.",
                            bundle: AppShellResources.strings,
                            comment: "Placeholder message of the Timeline section.")
  }
  static var placeholderUnavailable: LocalizedStringResource {
    LocalizedStringResource("placeholder.unavailable", defaultValue: "This section isn't available in this build.",
                            bundle: AppShellResources.strings,
                            comment: "Placeholder message for a section with no registered screen.")
  }
  static var launchingLabel: LocalizedStringResource {
    LocalizedStringResource("launching.label", defaultValue: "Loading saved servers",
                            bundle: AppShellResources.strings,
                            comment: "Accessibility label of the progress indicator shown while saved servers load.")
  }
  static var chromeServerA11yHint: LocalizedStringResource {
    LocalizedStringResource("chrome.server.a11yHint", defaultValue: "Opens the server switcher.",
                            bundle: AppShellResources.strings,
                            comment: "Accessibility hint of the active-server button.")
  }
  static var chromeSwitcherButton: LocalizedStringResource {
    LocalizedStringResource("chrome.switcher.button", defaultValue: "Servers",
                            bundle: AppShellResources.strings,
                            comment: "Toolbar button that opens the server switcher.")
  }
  static var chromeNoServer: LocalizedStringResource {
    LocalizedStringResource("chrome.noServer", defaultValue: "No server",
                            bundle: AppShellResources.strings,
                            comment: "Shown in the chrome when no server is active.")
  }
  static var switcherTitle: LocalizedStringResource {
    LocalizedStringResource("switcher.title", defaultValue: "Servers",
                            bundle: AppShellResources.strings,
                            comment: "Title of the server switcher.")
  }
  static var switcherAdd: LocalizedStringResource {
    LocalizedStringResource("switcher.add", defaultValue: "Add server",
                            bundle: AppShellResources.strings,
                            comment: "Server switcher row that starts adding a server.")
  }
  static var switcherDone: LocalizedStringResource {
    LocalizedStringResource("switcher.done", defaultValue: "Done",
                            bundle: AppShellResources.strings,
                            comment: "Button that closes the server switcher.")
  }
  static var switcherRowActive: LocalizedStringResource {
    LocalizedStringResource("switcher.row.active", defaultValue: "Active",
                            bundle: AppShellResources.strings,
                            comment: "Accessibility value of the active server's row.")
  }
  static var switcherSwitching: LocalizedStringResource {
    LocalizedStringResource("switcher.switching", defaultValue: "Switching…",
                            bundle: AppShellResources.strings,
                            comment: "Accessibility value of a row while switching to it.")
  }
  static var handshakeCompatible: LocalizedStringResource {
    LocalizedStringResource("handshake.compatible", defaultValue: "Compatible",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the last check found a compatible server.")
  }
  static var handshakeServerTooOld: LocalizedStringResource {
    LocalizedStringResource("handshake.serverTooOld", defaultValue: "Incompatible: update server",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the server is too old for this app.")
  }
  static var handshakeClientTooOld: LocalizedStringResource {
    LocalizedStringResource("handshake.clientTooOld", defaultValue: "Incompatible: update app",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: this app is too old for the server.")
  }
  static var handshakeUnreachable: LocalizedStringResource {
    LocalizedStringResource("handshake.unreachable", defaultValue: "Unreachable",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the last check could not reach the server.")
  }
  static var handshakeCertificateNotTrusted: LocalizedStringResource {
    LocalizedStringResource("handshake.certificateNotTrusted", defaultValue: "Certificate not trusted",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the server's certificate is not trusted.")
  }
  static var handshakeNonPulse: LocalizedStringResource {
    LocalizedStringResource("handshake.nonPulse", defaultValue: "Not a Pulse server response",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the answer was not from Pulse.")
  }
  static var handshakeServerStarting: LocalizedStringResource {
    LocalizedStringResource("handshake.serverStarting", defaultValue: "Server starting",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the server was still starting.")
  }
  static var handshakeServerUnhealthy: LocalizedStringResource {
    LocalizedStringResource("handshake.serverUnhealthy", defaultValue: "Server unhealthy",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the server reported a problem.")
  }
  static var handshakeNeverChecked: LocalizedStringResource {
    LocalizedStringResource("handshake.neverChecked", defaultValue: "Not checked yet",
                            bundle: AppShellResources.strings,
                            comment: "Server-list status: the server has never been checked.")
  }
  static func chromeServerA11yLabel(nickname: String, state: String) -> LocalizedStringResource {
    LocalizedStringResource("chrome.server.a11yLabel %@ %@", defaultValue: "Active server: \(nickname). \(state).",
                            bundle: AppShellResources.strings,
                            comment: "Accessibility label of the active-server button. 1: the server's nickname. 2: its connection state.")
  }
  static func serverChecked(time: String) -> LocalizedStringResource {
    LocalizedStringResource("server.checked %@", defaultValue: "Checked \(time)",
                            bundle: AppShellResources.strings,
                            comment: "Secondary text of a server row. The argument is a relative time, e.g. \"5 minutes ago\".")
  }
}

// MARK: - Home

extension ShellStrings {
  static var homeContract: LocalizedStringResource {
    LocalizedStringResource("home.contract", defaultValue: "Contract version",
                            bundle: AppShellResources.strings,
                            comment: "Home row label: the contract version the server speaks.")
  }
  static func homeNicknameA11y(_ nickname: String) -> LocalizedStringResource {
    LocalizedStringResource("home.nickname.a11y %@", defaultValue: "Server: \(nickname)",
                            bundle: AppShellResources.strings,
                            comment: "VoiceOver label of the home's server name. The argument is the server's nickname.")
  }
  static func homeAddressA11y(_ address: String) -> LocalizedStringResource {
    LocalizedStringResource("home.address.a11y %@", defaultValue: "Address: \(address)",
                            bundle: AppShellResources.strings,
                            comment: "VoiceOver label of the home's server address. The argument is the address.")
  }
  static var homeCapabilities: LocalizedStringResource {
    LocalizedStringResource("home.capabilities", defaultValue: "Capabilities",
                            bundle: AppShellResources.strings,
                            comment: "Home row label: the optional features the server offers.")
  }
  static var homeValueUnknown: LocalizedStringResource {
    LocalizedStringResource("home.value.unknown", defaultValue: "Unknown",
                            bundle: AppShellResources.strings,
                            comment: "Home row value: the server has not reported this yet.")
  }
  static var homeValueNone: LocalizedStringResource {
    LocalizedStringResource("home.value.none", defaultValue: "None",
                            bundle: AppShellResources.strings,
                            comment: "Home row value: the server offers no optional features.")
  }
  static func homeLastEvent(time: String) -> LocalizedStringResource {
    LocalizedStringResource("home.lastEvent %@", defaultValue: "Last event at \(time)",
                            bundle: AppShellResources.strings,
                            comment: "Home row: when the last live event arrived. The argument is a time, e.g. 10:30:05.")
  }
  static var homeLastEventNever: LocalizedStringResource {
    LocalizedStringResource("home.lastEvent.never", defaultValue: "No live event yet",
                            bundle: AppShellResources.strings,
                            comment: "Home row: no live event has arrived from this server yet.")
  }
  static func homeRefreshed(time: String) -> LocalizedStringResource {
    LocalizedStringResource("home.refreshed %@", defaultValue: "Overview refreshed at \(time)",
                            bundle: AppShellResources.strings,
                            comment: "Home row: when the overview was last fetched. The argument is a time, e.g. 10:30:05.")
  }
  static var homeRefreshedNever: LocalizedStringResource {
    LocalizedStringResource("home.refreshed.never", defaultValue: "Overview not refreshed yet",
                            bundle: AppShellResources.strings,
                            comment: "Home row: the overview has not been fetched from this server yet.")
  }
}
