import Testing
@testable import DebugSupport
import PulseTestSupport

@Suite("UI-test launch flags match DebugLaunchArguments", .tags(.sourceScan))
struct LaunchFlagParityTests {
  @Test func flagsMatch() throws {
    let launcher = try SourceTree.read("PulseUITests/Support/AppLauncher.swift")
    for flag in [DebugLaunchArguments.mockServerFlag, DebugLaunchArguments.stateOverrideFlag,
                 DebugLaunchArguments.stubScannerFlag, DebugLaunchArguments.stubCameraPermissionFlag,
                 DebugLaunchArguments.resetStateFlag, DebugLaunchArguments.timelinePausedOffsetFlag] {
      #expect(launcher.contains("\"\(flag)\""), "AppLauncher lacks \(flag)")
    }
  }
}
