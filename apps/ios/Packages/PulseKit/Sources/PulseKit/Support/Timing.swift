import Foundation

/// Every duration the feature uses. Tests inject a clock; they never edit these.
public enum Timing {
  /// No tick and no heartbeat for this long ⇒ stale. Three 5 s keep-alives.
  public static let stale: Duration = .seconds(15)
  /// Session request timeout, so an unanswered handshake is unreachable within 10 s.
  public static let sessionTimeout: Duration = .seconds(8)
  /// Read request timeout.
  public static let readTimeout: Duration = .seconds(15)
  /// Stream response headers must arrive by then.
  public static let streamConnect: Duration = .seconds(10)
  /// URLSession idle backstop for the stream; above `stale`.
  public static let streamIdle: Duration = .seconds(60)
  /// Reconnect floor until a `retry:` is seen (the server's `SSE_RETRY_MS`).
  public static let defaultRetryFloor: Duration = .seconds(10)
  /// Backoff cap. A floor above it wins.
  public static let reconnectCap: Duration = .seconds(60)
  /// How long a claimed link parameter waits for its claimant after handoff-ready.
  public static let claimHold: Duration = .seconds(30)
  /// Upper bound on removal cleanup.
  public static let removalCleanup: Duration = .seconds(5)
  /// Scanner ignores a repeat of the same rejected payload for this long.
  public static let scanDebounce: Duration = .seconds(2)
}

extension Duration {
  /// This duration in seconds, for Foundation APIs that take `TimeInterval`.
  var timeInterval: TimeInterval {
    let c = components
    return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
  }
}
