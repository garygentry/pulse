import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import Observation
import PulseKit

/// All monitoring state for one active server. Discarded whole on a switch: filters, search, tabs and timeline
/// state live only in memory and die with the session.
///
/// Concurrency: `@MainActor @Observable`.
@MainActor @Observable
public final class MonitoringSession {
  /// The server this session belongs to (id and base URL for the client-resolution guard).
  public let server: SavedServer
  /// The overview view store.
  public let overview: ViewStore<OverviewSnapshotV2>
  /// The alerts view store.
  public let alerts: ViewStore<AlertsPayload>
  /// The estate view store.
  public let estate: ViewStore<EstatePayload>
  /// The timeline view store.
  public let timeline: ViewStore<TimelinePayload>

  /// The Alerts tab. In memory only.
  public var alertsTab: AlertsTab = .firing
  /// The Firing facet selection.
  public var alertFilters: FacetSelection = .none
  /// The Estate tab.
  public var estateTab: EstateTab = .inventory
  /// The Inventory search text.
  public var estateSearch: String = ""
  /// The Findings filter.
  public var findingsFilter: FindingsFilter = .none
  /// The Timeline range.
  public var timelineRange: RangeID = .h24
  /// The paused window end; `nil` is live.
  public var timelinePausedAt: Date?
  /// The lane to scroll to after a timeline route, cleared once shown.
  public var timelineSelection: String?

  /// Last-seen alerts and targets for this session.
  public let detailMemory = DetailMemory()
  /// The section on view, set by each root's `onAppear`.
  public var visibleSection: AppSection?

  /// The detail on top of the visible section, set by detail views on appear and cleared on disappear.
  var visibleDetail: VisibleDetail?

  /// Which detail kind is on view. Temporary until the navigation destination type lands.
  enum VisibleDetail: Sendable, Equatable { case alert, target }

  @ObservationIgnored unowned let context: any MonitoringStoreContext
  @ObservationIgnored let readerResolver: ReaderResolver
  /// Sleeping for history timers and overloaded retries. The public `clock` is the estate clock.
  @ObservationIgnored let sleepClock: any Clock<Duration>
  @ObservationIgnored let wallClock: @Sendable () -> Date
  /// `true` while the app is in the background.
  private(set) var isBackgrounded = false
  /// Set by `cancel()`; nothing issues or applies afterwards.
  private(set) var isDiscarded = false

  /// Builds every store and starts `overview` at once (landing section, badge, estate clock).
  /// `backgrounded: true` suspends every store first, so nothing is issued until the app is active.
  init(server: SavedServer, context: any MonitoringStoreContext, readerResolver: @escaping ReaderResolver,
       clock: any Clock<Duration> = ContinuousClock(), wallClock: @escaping @Sendable () -> Date = { Date() },
       backgrounded: Bool = false) {
    self.server = server
    self.context = context
    self.readerResolver = readerResolver
    self.sleepClock = clock
    self.wallClock = wallClock
    // The stores' screen closures need the session, which is not fully initialised yet: they read it through a box
    // filled in at the end of init.
    let owner = WeakSessionBox()
    func screen(_ view: ViewKind) -> @MainActor () -> String {
      { [owner] in owner.session?.screenID ?? view.rawValue }
    }
    overview = ViewStore(view: .overview, server: server, context: context, readerResolver: readerResolver,
                         wallClock: wallClock, screen: screen(.overview),
                         fetch: { reader throws(PulseError) in try await reader.overview() })
    alerts = ViewStore(view: .alerts, server: server, context: context, readerResolver: readerResolver,
                       wallClock: wallClock, screen: screen(.alerts),
                       fetch: { reader throws(PulseError) in try await reader.alerts() })
    estate = ViewStore(view: .estate, server: server, context: context, readerResolver: readerResolver,
                       wallClock: wallClock, screen: screen(.estate),
                       fetch: { reader throws(PulseError) in try await reader.estate() })
    timeline = ViewStore(view: .timeline, server: server, context: context, readerResolver: readerResolver,
                         wallClock: wallClock, screen: screen(.timeline),
                         fetch: { reader throws(PulseError) in try await reader.timeline() })
    owner.session = self

    overview.onApply = { [weak self] value in
      guard let self else { return }
      self.detailMemory.remember(overview: value, estate: self.estate.value)
    }
    alerts.onApply = { [weak self] value in
      self?.detailMemory.remember(alerts: value.alerts)
    }
    estate.onApply = { [weak self] value in
      guard let self else { return }
      self.detailMemory.remember(overview: self.overview.value, estate: value)
    }

    if backgrounded {
      for suspend in [overview.suspend, alerts.suspend, estate.suspend, timeline.suspend]
        as [@MainActor () -> Void] { suspend() }
      isBackgrounded = true
    }
    overview.ensureStarted()
  }

  /// Builds a session reading through `store.client`, resolved per fetch.
  public convenience init(server: SavedServer, store: ConnectionStore) {
    self.init(server: server, context: store, readerResolver: { [weak store] in store?.client })
  }

  // MARK: Derived state

  /// The Overview firing count when overview data is shown (loaded, live, stale or unreachable); `nil` when 0, with
  /// no data, when incompatible, for a non-active server or after discard. Never 0.
  public var badgeCount: Int? {
    guard !isDiscarded, context.active?.id == server.id else { return nil }
    guard case .loaded = overview.phase, let snapshot = overview.value else { return nil }
    guard let state = context.state, !state.isIncompatible else { return nil }
    let count = OverviewSummary.firingCount(snapshot)
    return count > 0 ? count : nil
  }

  /// The estate clock from the latest overview value, or `.utc`.
  public var clock: EstateClock {
    guard let estate = overview.value?.estate else { return .utc }
    return EstateClock(timezone: estate.timezone, fallback: estate.tzFallback)
  }

  /// Stable screen id for failure entries and logs; never contains user data. A detail wins over the section.
  var screenID: String {
    switch visibleDetail {
    case .alert: return "alertDetail"
    case .target: return "targetDetail"
    case nil: break
    }
    switch visibleSection {
    case .overview: return "overview"
    case .alerts: return "alerts.\(alertsTab.rawValue)"
    case .estate: return "estate.\(estateTab.rawValue)"
    case .timeline: return "timeline"
    case .settings, nil: return "none"
    }
  }

  /// The stores the screen on view needs. A detail wins over the section.
  var visibleStores: StoreSet {
    switch visibleDetail {
    case .alert: return [.alerts, .estate, .overview]
    case .target: return [.overview, .estate, .timeline]
    case nil: break
    }
    switch visibleSection {
    case .overview: return .overview
    case .alerts: return .alerts
    case .estate: return .estate
    case .timeline: return [.overview, .timeline]
    case .settings, nil: return []
    }
  }

  // MARK: Actions

  /// Pull to refresh: refreshes the visible stores concurrently; completes when all finish.
  func refreshVisible() async {
    let tasks = visibleStores.refreshers(in: self).map { refresh in Task { @MainActor in await refresh() } }
    for task in tasks { await task.value }
  }

  /// Called by the coordinator when the session is discarded. Cancels every store; nothing applies afterwards.
  func cancel() {
    isDiscarded = true
    for cancel in [overview.cancel, alerts.cancel, estate.cancel, timeline.cancel] as [@MainActor () -> Void] {
      cancel()
    }
  }
}

/// Lets the stores' screen closures reach the session that owns them without a retain cycle.
@MainActor
private final class WeakSessionBox {
  weak var session: MonitoringSession?
}
