import Foundation

/// Monitoring durations. Caseless namespace.
public enum MonitoringTiming {
  /// History chart refresh period while visible, foregrounded and live.
  public static let historyRefresh: Duration = .seconds(60)
  /// How long a cross-server list-route intent waits for its session.
  public static let routeIntentHold: Duration = .seconds(10)
  /// Minimum delay before retrying an overloaded history read when `Retry-After` is absent.
  public static let overloadedRetryFloor: Duration = .seconds(1)
  /// How long a Timeline lane stays outlined after a route selected it.
  public static let selectionHighlight: Duration = .seconds(2)
  /// How often the Timeline's live "now" advances.
  public static let timelineNowTick: Duration = .seconds(60)
}
