import Foundation
import NotificationsCore

/// Which payload-only label is shown.
enum PayloadOnlyLabel: Sendable, Equatable {
  /// The notification belongs to the push server, which is not live (inactive, loading, unreachable or stale), or the
  /// tap readiness hold expired.
  case serverUnreachable
  /// The notification belongs to a former push server, a server no longer saved, or push off.
  case serverNoLongerConnected
}

/// What the tap router hands to the sheet. Lives only in the coordinator's presentation state; never persisted.
struct PayloadSheetContent: Sendable, Equatable {
  let snapshot: PayloadSnapshot
  let label: PayloadOnlyLabel
  /// The attributed server's nickname when it is still saved.
  let serverName: String?
  /// Set only when a handoff to live detail is armed (the push server with a valid fingerprint). Drives the handoff
  /// note only.
  let handoffServerName: String?
}
