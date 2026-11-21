#if DEBUG
import Foundation
import ConnectionStore

/// Names accepted by `-PulseDebugStateOverride`, one per `ConnectionState` case and variant. Debug builds only.
public enum DebugStateOverride: String, CaseIterable, Sendable {
  case loading = "loading"
  case loadingServerStarting = "loading.serverStarting"
  case live = "live"
  case stale = "stale"
  case unreachable = "unreachable"
  case certificateNotTrusted = "certificateNotTrusted"
  case unhealthyBundle = "serverUnhealthy.bundle"
  case unhealthyAPI = "serverUnhealthy.api"
  case unhealthyDecoding = "serverUnhealthy.decoding"
  case unhealthyNonPulse = "serverUnhealthy.nonPulse"
  case incompatibleUpdateApp = "incompatible.updateApp"
  case incompatibleUpdateServer = "incompatible.updateServer"

  /// The forced state. Timestamps are relative to `now` so screenshots show realistic ages.
  public func state(now: Date) -> ConnectionState {
    switch self {
    case .loading: .loading(serverStarting: false)
    case .loadingServerStarting: .loading(serverStarting: true)
    case .live: .live(lastHeard: now)
    case .stale: .stale(lastHeard: now.addingTimeInterval(-125))  // "2 minutes ago"
    case .unreachable: .unreachable
    case .certificateNotTrusted: .certificateNotTrusted
    case .unhealthyBundle:
      .serverUnhealthy(reason: .bundle(kind: "missing", message: "Required estate model is missing."))
    case .unhealthyAPI:
      .serverUnhealthy(reason: .api(code: "INTERNAL_ERROR", message: "Unexpected server fault."))
    case .unhealthyDecoding: .serverUnhealthy(reason: .decoding)
    case .unhealthyNonPulse: .serverUnhealthy(reason: .nonPulse)
    case .incompatibleUpdateApp: .incompatible(.updateApp)
    case .incompatibleUpdateServer: .incompatible(.updateServer)
    }
  }
}
#endif
