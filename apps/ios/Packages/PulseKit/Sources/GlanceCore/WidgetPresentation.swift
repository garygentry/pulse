import Foundation
import MonitoringCore
import PulseKit

/// The same six raw values as StatusUI `Tone`. The UI maps with `Tone(rawValue:)`; there is never a colour here.
public enum GlanceTone: String, CaseIterable, Sendable, Hashable {
  case ok, warn, danger, info, pending, neutral
}

/// Copy keys for widget and control text. The strings live in the widget extension's string catalog; GlanceCore holds
/// keys only, never user-facing text.
public enum WidgetCopyKey: String, CaseIterable, Sendable {
  case notSetUp = "glance.widget.state.notSetUp"
  case serverRemoved = "glance.widget.state.serverRemoved"
  case loading = "glance.widget.state.loading"
  case incompatible = "glance.widget.state.incompatible"
  case unreachable = "glance.widget.state.unreachable"
  case timeout = "glance.widget.state.timeout"
  case certificate = "glance.widget.state.certificate"
  case nonPulse = "glance.widget.state.nonPulse"
  case serverError = "glance.widget.state.serverError"
  case alertDataNotCurrent = "glance.widget.state.alertDataNotCurrent"
  /// The alert source never succeeded.
  case alertDataUnavailable = "glance.widget.state.alertDataUnavailable"
  case stale = "glance.widget.state.stale"
  case current = "glance.widget.state.current"
  case noFiringAlerts = "glance.widget.list.noFiringAlerts"
  /// "+%lld more".
  case moreCount = "glance.widget.list.more"
  /// "As of %@".
  case asOf = "glance.widget.asOf"
  case lastGoodAt = "glance.widget.lastGoodAt"
  case lastGoodUnavailable = "glance.widget.lastGoodUnavailable"
  case controlUnavailable = "glance.control.unavailable"
  case controlStale = "glance.control.stale"
}

/// Everything a widget view needs to render one `WidgetState`. Status is always tone + symbol + text.
public struct WidgetPresentation: Sendable, Equatable {
  /// The state badge.
  public enum Badge: Sendable, Equatable {
    /// Render with StatusUI's target-status table for `worst` (tone, symbol and text from the shared table).
    case health(TargetStatus)
    /// A glance state: tone, SF Symbol name and copy key.
    case state(tone: GlanceTone, symbol: String, text: WidgetCopyKey)
  }

  public var badge: Badge
  /// Worst host status when values are shown; nil otherwise.
  public var health: TargetStatus?
  /// `EstateHealth.firingCount` when values are shown; nil otherwise (never 0 by default).
  public var firingCount: Int?
  /// True only for `.current`. A view must not present a non-current count as current.
  public var countIsCurrent: Bool
  /// True only for `.current` with `FiringStrip` notice `.noFiringAlerts`. The only path to "No firing alerts".
  public var showsAllClear: Bool
  /// `fetchedAt` for "As of {time}" where there is room; nil when there are no values.
  public var asOf: Date?
  /// Circular and inline show only this glyph instead of "as of". True for every non-current state with values.
  public var showsStaleGlyph: Bool
  /// The not-current detail (`lastGoodAt`/`lastGoodUnavailable`/`alertDataUnavailable`); nil otherwise.
  public var lastGood: FiringStripState.LastGood?
  /// The overview to list rows from (`WidgetAlertList`); nil when there are no values.
  public var overview: OverviewSnapshotV2?

  public init(badge: Badge, health: TargetStatus? = nil, firingCount: Int? = nil, countIsCurrent: Bool = false,
              showsAllClear: Bool = false, asOf: Date? = nil, showsStaleGlyph: Bool = false,
              lastGood: FiringStripState.LastGood? = nil, overview: OverviewSnapshotV2? = nil) {
    self.badge = badge
    self.health = health
    self.firingCount = firingCount
    self.countIsCurrent = countIsCurrent
    self.showsAllClear = showsAllClear
    self.asOf = asOf
    self.showsStaleGlyph = showsStaleGlyph
    self.lastGood = lastGood
    self.overview = overview
  }

  /// The stale glyph's SF Symbol (all placements).
  public static let staleSymbol = "clock.badge.exclamationmark"

  /// SF Symbols for the glance states. Each one that has an app connection-state meaning uses the same symbol as the
  /// app's connection-state presentation, so a server reads the same in the widget and in the app.
  public enum Symbol {
    public static let notSetUp = "plus.circle"
    public static let serverRemoved = "exclamationmark.triangle"
    public static let loading = "hourglass"
    public static let incompatible = "arrow.up.circle"
    public static let unreachable = "xmark.circle"
    public static let certificate = "exclamationmark.octagon"
    public static let serverUnhealthy = "exclamationmark.triangle"
    public static let alertDataNotCurrent = "exclamationmark.triangle"
  }

  /// Pure map from state to presentation inputs.
  public static func make(_ state: WidgetState) -> WidgetPresentation {
    switch state {
    case .notSetUp:
      return WidgetPresentation(badge: .state(tone: .neutral, symbol: Symbol.notSetUp, text: .notSetUp))
    case .serverRemoved:
      return WidgetPresentation(badge: .state(tone: .warn, symbol: Symbol.serverRemoved, text: .serverRemoved))
    case .loading:
      return WidgetPresentation(badge: .state(tone: .pending, symbol: Symbol.loading, text: .loading))
    case .incompatible:
      return WidgetPresentation(badge: .state(tone: .danger, symbol: Symbol.incompatible, text: .incompatible))
    case .unreachable(let last):
      let (symbol, key) = unreachableBadge(last?.lastError)
      var presentation = WidgetPresentation(badge: .state(tone: .danger, symbol: symbol, text: key))
      if let last, last.overview != nil {
        presentation.fillValues(from: last)
        presentation.showsStaleGlyph = true
      }
      return presentation
    case .alertDataNotCurrent(let snapshot, let lastGood):
      let key: WidgetCopyKey = lastGood == .never ? .alertDataUnavailable : .alertDataNotCurrent
      var presentation = WidgetPresentation(badge: .state(tone: .warn, symbol: Symbol.alertDataNotCurrent, text: key),
                                            showsStaleGlyph: true, lastGood: lastGood)
      presentation.fillValues(from: snapshot)
      return presentation
    case .stale(let snapshot):
      var presentation = WidgetPresentation(badge: .state(tone: .warn, symbol: staleSymbol, text: .stale),
                                            showsStaleGlyph: true)
      presentation.fillValues(from: snapshot)
      return presentation
    case .current(let snapshot):
      let worst = snapshot.overview.map { OverviewSummary.health($0).worst } ?? .unknown
      var presentation = WidgetPresentation(badge: .health(worst), countIsCurrent: true)
      presentation.fillValues(from: snapshot)
      if let overview = snapshot.overview {
        presentation.showsAllClear = FiringStrip.decide(overview, viewIsLive: true).notice == .noFiringAlerts
      }
      return presentation
    }
  }

  /// The unreachable badge for the last fetch error; nil reads as plain unreachable.
  static func unreachableBadge(_ error: GlanceFetchError?) -> (symbol: String, key: WidgetCopyKey) {
    switch error {
    case .unreachable, .incompatible, nil: (Symbol.unreachable, .unreachable)
    case .timeout: (Symbol.unreachable, .timeout)
    case .certificate: (Symbol.certificate, .certificate)
    case .nonPulse: (Symbol.serverUnhealthy, .nonPulse)
    case .server: (Symbol.serverUnhealthy, .serverError)
    }
  }

  private mutating func fillValues(from snapshot: GlanceSnapshot) {
    guard let overview = snapshot.overview else { return }
    let estate = OverviewSummary.health(overview)
    health = estate.worst
    firingCount = estate.firingCount
    asOf = snapshot.fetchedAt
    self.overview = overview
  }
}

/// What the Control Center control's label shows. It never writes.
public enum FiringControlValue: Sendable, Equatable {
  /// Current count.
  case count(Int)
  /// Last count, explicitly marked stale (stale, alert data not current, or unreachable with values).
  case stale(Int)
  /// No usable count (not set up, removed, loading, incompatible, unreachable without values).
  case unavailable

  /// `.current(s)` → `.count`; `.stale`/`.alertDataNotCurrent`/`.unreachable(last)` with an overview → `.stale`;
  /// everything else → `.unavailable`. The count is `OverviewSummary.firingCount`.
  public static func make(_ state: WidgetState) -> FiringControlValue {
    switch state {
    case .current(let snapshot):
      guard let overview = snapshot.overview else { return .unavailable }
      return .count(OverviewSummary.firingCount(overview))
    case .stale(let snapshot), .alertDataNotCurrent(let snapshot, _), .unreachable(last: .some(let snapshot)):
      guard let overview = snapshot.overview else { return .unavailable }
      return .stale(OverviewSummary.firingCount(overview))
    case .notSetUp, .serverRemoved, .loading, .incompatible, .unreachable(last: nil):
      return .unavailable
    }
  }
}
