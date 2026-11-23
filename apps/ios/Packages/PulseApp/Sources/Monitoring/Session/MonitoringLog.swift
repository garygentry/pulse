import Foundation
import OSLog
import PulseKit

/// The `LogCategory.monitoring` events. Every field is a fixed vocabulary value; none is user data.
enum MonitoringLog {
  static let logger = Logger.pulse(.monitoring)

  /// `monitoring.read.failed view=<view> screen=<screen> error=<case>`, level `.notice`.
  static func readFailed(view: ViewKind, screen: String, error: PulseError) {
    logger.notice("""
      monitoring.read.failed view=\(view.rawValue, privacy: .public) screen=\(screen, privacy: .public) \
      error=\(error.monitoringCaseName, privacy: .public)
      """)
  }
}

extension PulseError {
  /// `unreachable`, `timeout`, `certificateUntrusted`, `nonPulse`, `notReady`, `server`, `bundle`, `decoding`,
  /// `incompatible` or `cancelled`: the case name only, never an associated value.
  var monitoringCaseName: String {
    switch self {
    case .unreachable: "unreachable"
    case .timeout: "timeout"
    case .certificateUntrusted: "certificateUntrusted"
    case .nonPulse: "nonPulse"
    case .notReady: "notReady"
    case .server: "server"
    case .bundle: "bundle"
    case .decoding: "decoding"
    case .incompatible: "incompatible"
    case .cancelled: "cancelled"
    }
  }
}
