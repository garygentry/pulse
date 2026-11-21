#if DEBUG
import Foundation

/// The debug launch arguments of this process. Debug builds only.
public struct DebugLaunchArguments: Sendable, Equatable {
  public static let mockServerFlag = "-PulseDebugMockServer"
  public static let stateOverrideFlag = "-PulseDebugStateOverride"
  public static let stubScannerFlag = "-PulseStubScanner"
  public static let stubCameraPermissionFlag = "-PulseStubCameraPermission"
  public static let resetStateFlag = "-PulseResetState"

  /// Every debug flag name, in declaration order.
  public static let allFlags = [
    mockServerFlag, stateOverrideFlag, stubScannerFlag, stubCameraPermissionFlag, resetStateFlag,
  ]
}
#endif
