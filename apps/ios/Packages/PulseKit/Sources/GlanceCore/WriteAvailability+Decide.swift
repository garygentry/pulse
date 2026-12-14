import Foundation
import PulseKit

extension WriteAvailability {
  /// Decides write availability for a server. The first matching row wins:
  /// 1. Not the push server → nothing, `.notPushServer`.
  /// 2. Capabilities unknown or without `writes` (a server that predates writes) → nothing, `.unsupported`.
  /// 3. No hint yet → nothing, `.unsupported`.
  /// 4. Otherwise the hint's `ack` and `silence`; the reason is nil when both are true, else the hint's denial
  ///    (or `.unsupported` when it has none).
  public static func decide(
    server: GlanceServerKey,
    isPushServer: Bool,
    capabilities: [ServerCapability]?,
    hint: DeviceWriteHint?
  ) -> WriteAvailability {
    guard isPushServer else {
      return WriteAvailability(ack: false, silence: false, reason: .notPushServer)
    }
    guard let capabilities, capabilities.contains(KnownCapability.writes) else {
      return .none
    }
    guard let hint else {
      return .none
    }
    let reason: WriteDenial? = (hint.ack && hint.silence) ? nil : (hint.denial ?? .unsupported)
    return WriteAvailability(ack: hint.ack, silence: hint.silence, reason: reason)
  }
}
