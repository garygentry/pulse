/// The camera state the scan screen renders. Raw values are the `-PulseStubCameraPermission` argument values.
public enum CameraPermission: String, Sendable, Hashable, CaseIterable {
  /// The operator has not been asked. The screen shows an explanation and "Allow camera".
  case notDetermined
  /// Scanning can run.
  case authorized
  /// The operator declined. Explanation, Settings link, "Enter address".
  case denied
  /// Blocked by Screen Time or a device profile. Explanation, Settings link, "Enter address".
  case restricted
  /// No video capture device (the simulator, or no usable camera). Explanation, Settings link, "Enter address".
  case unavailable

  /// `true` only for `.authorized`.
  public var canScan: Bool { self == .authorized }
}
