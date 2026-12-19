import Foundation
import OSLog

/// `os.Logger` categories. Subsystem: `Bundle.main.bundleIdentifier ?? "pulse"`.
///
/// Logging rules for every caller:
/// - Entries are structured: an event name first, then `key=value` interpolations, each with an explicit
///   `privacy:` argument.
/// - Server addresses (a `URL`, a host, or any string that may contain one): `privacy: .private`.
///   `ServerID`: `privacy: .public`.
/// - Server-supplied message text: `privacy: .private`.
/// - Unclaimed link parameters: name `.public`, value `.private`. Claimed parameters and connect-link extras
///   never reach a logger.
/// - `DecodingDiagnostics`, enum case names, status codes, counts and durations: `.public`.
public enum LogCategory: String, Sendable, CaseIterable {
  /// Connection state changes.
  case connection
  /// Session handshake and compatibility.
  case handshake
  /// Live event stream lifecycle.
  case stream
  /// Request pipeline and classified errors.
  case client
  /// Saved-server persistence and mutations.
  case store
  /// Add pipeline and link-parameter broker events.
  case onboarding
  /// Router and route-registry events.
  case routing
  /// Monitoring screens: current-view and history read failures, rejected monitoring routes.
  case monitoring
  /// Notifications: push registration, pairing and delivery.
  case notifications
  /// Glance: widgets, app-group storage, phone writes and Live Activities.
  case glance
}

extension Logger {
  /// The subsystem every Pulse logger uses.
  private static let pulseSubsystem = Bundle.main.bundleIdentifier ?? "pulse"

  /// A logger for `category`. PulseKit and ConnectionStore get loggers only through this.
  public static func pulse(_ category: LogCategory) -> Logger {
    Logger(subsystem: pulseSubsystem, category: category.rawValue)
  }
}
