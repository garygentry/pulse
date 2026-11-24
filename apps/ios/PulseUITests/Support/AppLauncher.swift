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

  var arguments: [String] {
    var a: [String] = []
    if resetState { a.append(Flag.resetState) }
    for url in mockServers { a += [Flag.mockServer, url.absoluteString] }
    if let s = stateOverride { a += [Flag.stateOverride, s] }
    for p in stubScannerPayloads { a += [Flag.stubScanner, p] }
    if let c = stubCameraPermission { a += [Flag.stubCameraPermission, c] }
    if let n = timelinePausedOffset { a += [Flag.timelinePausedOffset, String(n)] }
    a += ["-UIPreferredContentSizeCategoryName", contentSize.rawValue]
    return a
  }
}

@MainActor
enum AppLauncher {
  /// Launches `Pulse.app` with `configuration` and returns it.
  @discardableResult
  static func launch(_ configuration: LaunchConfiguration = .init()) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = configuration.arguments
    app.launch()
    return app
  }
}
