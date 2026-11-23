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
