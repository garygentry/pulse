import Foundation

/// A set of the four current views, used to say which stores the screen on view needs.
struct StoreSet: OptionSet, Sendable, Hashable {
  let rawValue: UInt8

  static let overview = StoreSet(rawValue: 1)
  static let alerts = StoreSet(rawValue: 2)
  static let estate = StoreSet(rawValue: 4)
  static let timeline = StoreSet(rawValue: 8)

  /// `refresh()` of each member store of `session`, in `overview`, `alerts`, `estate`, `timeline` order.
  @MainActor
  func refreshers(in session: MonitoringSession) -> [@MainActor () async -> Void] {
    var result: [@MainActor () async -> Void] = []
    if contains(.overview) { result.append { await session.overview.refresh() } }
    if contains(.alerts) { result.append { await session.alerts.refresh() } }
    if contains(.estate) { result.append { await session.estate.refresh() } }
    if contains(.timeline) { result.append { await session.timeline.refresh() } }
    return result
  }
}

/// Applies scene phase to the current session. Owned by the coordinator.
///
/// Concurrency: `@MainActor`.
@MainActor
final class ForegroundObserver {
  /// `true` after `enteredBackground` until `becameActive`. Starts `false`: launch is foreground.
  private(set) var isBackgrounded = false

  /// The scene entered the background: suspend the session's stores and loaders, keeping their values.
  func enteredBackground(_ session: MonitoringSession?) {
    guard !isBackgrounded else { return }
    isBackgrounded = true
    session?.enterBackground()
  }

  /// The scene became active. The first `.active` after launch is a no-op, as in the connection store.
  func becameActive(_ session: MonitoringSession?) {
    guard isBackgrounded else { return }
    isBackgrounded = false
    session?.enterForeground()
  }
}
