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
  /// Push write timeout: redeem, PUT, DELETE. A timeout stays distinct from unreachable.
  public static let pushWriteTimeout: Duration = .seconds(10)
  /// How long registration waits for the APNs token after asking the system to register.
  public static let apnsTokenWait: Duration = .seconds(5)
  /// How long a notification tap waits for notifications start-up before it is released anyway. Below the 2 s
  /// cold-launch budget, so the hold-expired path still lands within it.
  public static let tapReadinessHold: Duration = .milliseconds(1500)
  /// An activation refreshes the push registration when the last successful refresh is older than this.
  public static let pushActivationRefresh: Duration = .seconds(24 * 60 * 60)
  /// Earliest-begin floor for the background push-registration refresh.
  public static let pushBackgroundRefresh: Duration = .seconds(24 * 60 * 60)
  /// A claimed notification action's completion handler is called by this long after receipt at the latest.
  public static let actionCompletionCap: Duration = .seconds(5)
  /// How long an action response that arrived before start-up waits for readiness. Leaves at least 1.5 s of the
  /// 4.5 s write deadline.
  public static let actionReadinessHold: Duration = .seconds(3)
}

extension Duration {
  /// This duration in seconds, for Foundation APIs that take `TimeInterval`.
  var timeInterval: TimeInterval {
    let c = components
    return TimeInterval(c.seconds) + TimeInterval(c.attoseconds) / 1e18
  }
}
