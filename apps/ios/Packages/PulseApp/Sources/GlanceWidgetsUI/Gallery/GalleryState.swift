#if DEBUG
import Foundation
import GlanceCore

/// One gallery state: every `WidgetState` case with a fixed fixture. The screenshot set and the accessibility audits
/// are keyed by these raw values, so never rename them.
public enum GalleryState: String, CaseIterable, Sendable, Identifiable {
  case notSetUp, serverRemoved, loading, incompatible, unreachableNoData, unreachableWithData, alertDataNotCurrent,
       stale, currentAllClear, currentFiring, currentOverflow

  /// The raw value.
  public var id: String { rawValue }

  /// The state, built from in-code fixtures (`GalleryFixtures`), at the fixed instant `GalleryFixtures.now`.
  public func widgetState() -> WidgetState {
    typealias F = GalleryFixtures
    switch self {
    case .notSetUp: return .notSetUp
    case .serverRemoved: return .serverRemoved
    case .loading: return .loading
    case .incompatible: return .incompatible
    case .unreachableNoData: return .unreachable(last: F.snapshot(alerts: nil, error: .unreachable))
    case .unreachableWithData:
      return .unreachable(last: F.snapshot(alerts: F.firingCount, fetchedAgo: F.unreachableAge, error: .unreachable))
    case .alertDataNotCurrent:
      return .alertDataNotCurrent(F.snapshot(alerts: F.firingCount, alertsOK: false),
                                  lastGood: .at(F.now.addingTimeInterval(-F.alertsLastGoodAge)))
    case .stale: return .stale(F.snapshot(alerts: F.firingCount, fetchedAgo: F.staleAge))
    case .currentAllClear: return .current(F.snapshot(alerts: 0))
    case .currentFiring: return .current(F.snapshot(alerts: F.firingCount))
    case .currentOverflow: return .current(F.snapshot(alerts: F.overflowCount))
    }
  }

  /// The timeline entry a widget view renders for this state at `GalleryFixtures.now`: the fixture server and
  /// nickname, except for the two states that have no resolved server.
  public func entry() -> GlanceEntry {
    let state = widgetState()
    switch state {
    case .notSetUp, .serverRemoved:
      return GlanceEntry(date: GalleryFixtures.now, state: state, server: nil, nickname: nil, isPinnedElsewhere: false)
    default:
      return GlanceEntry(date: GalleryFixtures.now, state: state, server: GalleryFixtures.serverKey,
                         nickname: GalleryFixtures.serverName, isPinnedElsewhere: false)
    }
  }
}
#endif
