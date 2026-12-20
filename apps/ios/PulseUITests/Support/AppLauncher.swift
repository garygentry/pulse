import XCTest

/// Launch-argument builder. Flag names mirror `DebugLaunchArguments` in DebugSupport; `LaunchFlagParityTests`
/// pins them.
struct LaunchConfiguration {
  enum Flag {
    static let mockServer = "-PulseDebugMockServer"
    static let stateOverride = "-PulseDebugStateOverride"
    static let stubScanner = "-PulseStubScanner"
    static let stubCameraPermission = "-PulseStubCameraPermission"
    static let resetState = "-PulseResetState"
    static let timelinePausedOffset = "-PulseDebugTimelinePausedOffset"
    static let stubAPNsToken = "-PulseStubAPNsToken"
    static let stubNotificationPermission = "-PulseStubNotificationPermission"
    static let injectNotification = "-PulseDebugInjectNotification"
    static let backgroundRefreshNow = "-PulseDebugBGRefreshNow"
    static let stickyArguments = "-PulseDebugStickyArguments"
    static let seedPushStatus = "-PulseDebugSeedPushStatus"
    static let delayNotificationsStart = "-PulseDebugDelayNotificationsStart"
    static let writes = "-PulseDebugWrites"
    static let injectAction = "-PulseDebugInjectAction"
    static let widgetGallery = "-PulseDebugWidgetGallery"
    static let liveActivityUpdate = "-PulseDebugLiveActivityUpdate"
  }
  enum ContentSize: String {
    case extraSmall = "UICTContentSizeCategoryXS"
    case standard = "UICTContentSizeCategoryL"
    case ax5 = "UICTContentSizeCategoryAccessibilityXXXL"
  }

  var mockServers: [URL] = []
  /// A `DebugStateOverride` raw value, e.g. "certificateNotTrusted".
  var stateOverride: String? = nil
  var stubScannerPayloads: [String] = []
  var stubCameraPermission: String? = nil
  /// Every PulseUITests launch resets by default. A cold-relaunch test sets it to `false`.
  var resetState = true
  var contentSize: ContentSize = .standard
  /// Seconds to seed each monitoring session's paused Timeline window into the past, or `nil` for live.
  var timelinePausedOffset: Int? = nil
  /// Lowercase hex APNs token, or `nil` for none (registration then fails). Tests use the all-zero placeholder.
  var stubAPNsToken: String? = nil
  /// A `DebugNotificationPermission` raw value, or `nil` for the live permission.
  var stubNotificationPermission: String? = nil
  /// Push-payload scenarios to inject after start, in order.
  var injectNotifications: [String] = []
  /// Run the background refresh handler once after start.
  var backgroundRefreshNow = false
  /// Keep these arguments for one later argument-less (Springboard cold) launch.
  var stickyArguments = false
  /// A notification status key to seed before start, or `nil` for none.
  var seedPushStatus: String? = nil
  /// Milliseconds (1...60000) that notifications start-up waits before it marks readiness, or `nil` for none.
  /// Hold-expiry tests use 2000; the not-ready audit uses 30000.
  var delayNotificationsStartMs: Int? = nil
  /// `-PulseDebugWrites` values (`available`, `denied:<reason>`, `latency:<ms>`), each sent as its own flag, in order.
  var debugWrites: [String] = []
  /// A notification action to deliver on a push-payload fixture after start, or `nil` for none.
  var injectAction: (fixture: String, action: String, text: String?)? = nil
  /// Show the widget gallery instead of the app root.
  var widgetGallery = false
  /// A Live Activity payload scenario to apply after start, or `nil` for none.
  var liveActivityUpdate: String? = nil

  var arguments: [String] {
    var a: [String] = []
    if resetState { a.append(Flag.resetState) }
    for url in mockServers { a += [Flag.mockServer, url.absoluteString] }
    if let s = stateOverride { a += [Flag.stateOverride, s] }
    for p in stubScannerPayloads { a += [Flag.stubScanner, p] }
    if let c = stubCameraPermission { a += [Flag.stubCameraPermission, c] }
    if let n = timelinePausedOffset { a += [Flag.timelinePausedOffset, String(n)] }
    if let t = stubAPNsToken { a += [Flag.stubAPNsToken, t] }
    if let p = stubNotificationPermission { a += [Flag.stubNotificationPermission, p] }
    for s in injectNotifications { a += [Flag.injectNotification, s] }
    if backgroundRefreshNow { a.append(Flag.backgroundRefreshNow) }
    if stickyArguments { a.append(Flag.stickyArguments) }
    if let k = seedPushStatus { a += [Flag.seedPushStatus, k] }
    if let ms = delayNotificationsStartMs { a += [Flag.delayNotificationsStart, String(ms)] }
    for w in debugWrites { a += [Flag.writes, w] }
    if let action = injectAction {
      a += [Flag.injectAction, action.fixture, action.action]
      if let text = action.text { a.append(text) }
    }
    if widgetGallery { a.append(Flag.widgetGallery) }
    if let s = liveActivityUpdate { a += [Flag.liveActivityUpdate, s] }
    a += ["-UIPreferredContentSizeCategoryName", contentSize.rawValue]
    return a
  }
}

@MainActor
enum AppLauncher {
  /// The contract-directory variable the test plans set for the runner; forwarded to the app, which reads push
  /// fixtures from it.
  static let contractDirectoryKey = "PULSE_CONTRACT_DIR"

  /// Launches `Pulse.app` with `configuration` and returns it. Also copies `PULSE_CONTRACT_DIR` from the runner's
  /// environment into the app's launch environment when present.
  @discardableResult
  static func launch(_ configuration: LaunchConfiguration = .init()) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = configuration.arguments
    if let contract = ProcessInfo.processInfo.environment[contractDirectoryKey], !contract.isEmpty {
      app.launchEnvironment[contractDirectoryKey] = contract
    }
    app.launch()
    return app
  }
}
