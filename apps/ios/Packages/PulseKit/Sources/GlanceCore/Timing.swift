import Foundation

/// Timing and freshness constants for widgets, writes and Live Activities. No other file holds these values.
public enum GlanceTiming {
  /// Data older than this is stale.
  public static let staleAfter: Duration = .seconds(30 * 60)
  /// Widget timeline reload policy after "now".
  public static let widgetReloadAfter: Duration = .seconds(15 * 60)
  /// Minimum gap between widget fetches for one server, counting failures.
  public static let widgetFetchThrottle: Duration = .seconds(60)
  /// Widget fetch request timeout.
  public static let widgetFetchTimeout: Duration = .seconds(8)
  /// App → widget reload coalescing, per widget kind.
  public static let appReloadCoalesce: Duration = .seconds(30)
  /// Write deadline measured from the operator's action. The result shows within 5 s: the second after the deadline
  /// covers the re-read and the system's delivery of a notice (about 0.4 s).
  public static let writeDeadline: Duration = .seconds(4)
  /// Minimum per-request timeout handed to URLSession.
  public static let writeMinimumTimeout: Duration = .milliseconds(500)
  /// Cap on deferring a notification-action completion.
  public static let actionCompletionCap: Duration = .seconds(5)
  /// Re-handshake the push server on foreground when its hint is older than this.
  public static let hintRefreshAfter: Duration = .seconds(15 * 60)
  /// Live Activity: the server's stale-date offset.
  public static let liveActivityStaleAfter: Duration = .seconds(15 * 60)
  /// Live Activity: the dismissal delay.
  public static let liveActivityDismissAfter: Duration = .seconds(15 * 60)
}

/// Widget list sizes at default text size.
public enum WidgetListLimits {
  public static let medium = 3
  public static let large = 8
}
