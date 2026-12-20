import Foundation
import GlanceCore

/// One in-flight fetch per server per extension process. Instances that ask while a fetch runs wait for its result.
public actor WidgetFetchGate {
  /// The process-wide gate.
  public static let shared = WidgetFetchGate()

  /// The caller's part in a refresh.
  public enum Role: Sendable {
    /// No fetch was running: the caller fetches and must call `end(_:result:)`.
    case leader
    /// A fetch was running: the leader's published snapshot, or nil when it was cancelled or wrote nothing.
    case follower(GlanceSnapshot?)
  }

  private var waiters: [GlanceServerKey: [CheckedContinuation<GlanceSnapshot?, Never>]] = [:]

  /// A fresh gate (tests); production uses `shared`.
  public init() {}

  /// `.leader` when no fetch for `server` is running; otherwise suspends until the leader ends, and returns its result.
  public func begin(_ server: GlanceServerKey, now: Date) async -> Role {
    guard waiters[server] != nil else {
      waiters[server] = []
      return .leader
    }
    let result = await withCheckedContinuation { continuation in
      waiters[server, default: []].append(continuation)
    }
    return .follower(result)
  }

  /// How many followers wait on `server`'s running fetch (tests and diagnostics).
  func waitingCount(for server: GlanceServerKey) -> Int {
    waiters[server]?.count ?? 0
  }

  /// Publish the leader's result and wake followers.
  public func end(_ server: GlanceServerKey, result: GlanceSnapshot?) {
    let waiting = waiters.removeValue(forKey: server) ?? []
    for continuation in waiting {
      continuation.resume(returning: result)
    }
  }
}
