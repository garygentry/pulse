import ConnectionStore
import Foundation
import PulseKit

/// The slice of `ConnectionStore` Monitoring reads and calls. Internal: tests substitute a fake context.
///
/// Concurrency: `@MainActor`. Every member is called on the main actor; nothing here suspends or throws.
@MainActor
protocol MonitoringStoreContext: AnyObject {
  /// `ConnectionStore.active` (observable).
  var active: SavedServer? { get }
  /// `ConnectionStore.state` (observable). `nil` with no active server.
  var state: ConnectionState? { get }
  /// `ConnectionStore.identityChanged(_:)`. The continuation is registered when this is called, not when iteration
  /// starts, so a caller that calls it synchronously misses no yield.
  func identityChanged(_ view: ViewKind) -> AsyncStream<Void>
  /// `ConnectionStore.reportReadFailure(_:view:server:)`. Ignored by the store for a non-active server.
  func reportReadFailure(_ error: PulseError, view: ViewKind, server: ServerID)
  /// `ConnectionStore.readFailures.record(_:server:)`. Ignored for a non-active server and for `.cancelled`.
  func recordReadFailure(_ entry: ReadFailureLog.Entry, server: ServerID)
}

extension ConnectionStore: MonitoringStoreContext {
  func recordReadFailure(_ entry: ReadFailureLog.Entry, server: ServerID) {
    readFailures.record(entry, server: server)
  }
  // `active`, `state`, `identityChanged(_:)` and `reportReadFailure(_:view:server:)` are the existing members.
}
