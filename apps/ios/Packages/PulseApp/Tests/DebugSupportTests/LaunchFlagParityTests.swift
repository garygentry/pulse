import Testing
@testable import DebugSupport
import PulseTestSupport

@Suite("UI-test launch flags match DebugLaunchArguments", .tags(.sourceScan))
struct LaunchFlagParityTests {
  @Test func flagsMatch() throws {
    #expect(DebugLaunchArguments.allFlags.count == 17, "the explicit list below must name every flag")
    let launcher = try SourceTree.read("PulseUITests/Support/AppLauncher.swift")
    for flag in [DebugLaunchArguments.mockServerFlag, DebugLaunchArguments.stateOverrideFlag,
                 DebugLaunchArguments.stubScannerFlag, DebugLaunchArguments.stubCameraPermissionFlag,
                 DebugLaunchArguments.resetStateFlag, DebugLaunchArguments.timelinePausedOffsetFlag,
                 DebugLaunchArguments.stubAPNsTokenFlag, DebugLaunchArguments.stubNotificationPermissionFlag,
                 DebugLaunchArguments.injectNotificationFlag, DebugLaunchArguments.backgroundRefreshNowFlag,
                 DebugLaunchArguments.stickyArgumentsFlag, DebugLaunchArguments.seedPushStatusFlag,
                 DebugLaunchArguments.delayNotificationsStartFlag, DebugLaunchArguments.writesFlag,
                 DebugLaunchArguments.injectActionFlag, DebugLaunchArguments.widgetGalleryFlag,
                 DebugLaunchArguments.liveActivityUpdateFlag] {
      #expect(launcher.contains("\"\(flag)\""), "AppLauncher lacks \(flag)")
    }
  }
}
