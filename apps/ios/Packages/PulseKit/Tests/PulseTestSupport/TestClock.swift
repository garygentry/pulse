import Foundation
import Synchronization

/// A manually driven clock for tests. Sleepers wake only when the test advances time past their deadline.
///
/// Concurrency: `Sendable`. All state is in a `Mutex`. `sleep(until:)` honours task cancellation by throwing
/// `CancellationError`. `advance` wakes sleepers in deadline order (ties in registration order) and lets each
/// woken task run before moving on, so chained timers within one advance fire correctly.
public final class TestClock: Clock, Sendable {
  public typealias Duration = Swift.Duration

  /// An instant: the offset from the clock's origin.
  public struct Instant: InstantProtocol, Sendable, Hashable, Comparable, CustomStringConvertible {
    public var offset: Swift.Duration
    public init(offset: Swift.Duration) { self.offset = offset }
    public func advanced(by duration: Swift.Duration) -> Instant { Instant(offset: offset + duration) }
    public func duration(to other: Instant) -> Swift.Duration { other.offset - offset }
    public static func < (lhs: Instant, rhs: Instant) -> Bool { lhs.offset < rhs.offset }
    public var description: String { "t+\(offset)" }
  }

  private struct Sleeper {
    let id: UInt64
    let deadline: Instant
    let continuation: CheckedContinuation<Void, any Error>
  }
  private struct State {
    var now: Instant
    var nextID: UInt64 = 0
    var sleepers: [UInt64: Sleeper] = [:]
    /// Ids cancelled before their continuation was registered.
    var cancelledEarly: Set<UInt64> = []
  }
  private enum Registration { case wait, resumeNow, cancelNow }

  private let state: Mutex<State>
  /// `Task.yield()` calls between waking one sleeper and looking for the next.
  private let settleYields: Int

  /// - Parameters:
  ///   - now: The starting offset. Default `.zero`.
  ///   - settleYields: Yields after each wake-up so woken tasks can register follow-up sleeps. Default 64.
  public init(now: Swift.Duration = .zero, settleYields: Int = 64) {
    self.state = Mutex(State(now: Instant(offset: now)))
    self.settleYields = settleYields
  }

  public var now: Instant { state.withLock { $0.now } }
  public var minimumResolution: Swift.Duration { .zero }

  /// Suspends until `advance` moves `now` to or past `deadline`. Returns at once if it is already past.
  /// - Throws: `CancellationError` if the task is cancelled before or while sleeping.
  public func sleep(until deadline: Instant, tolerance: Swift.Duration? = nil) async throws {
    try Task.checkCancellation()
    let id = state.withLock { s -> UInt64 in s.nextID += 1; return s.nextID }
    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
        let registration: Registration = state.withLock { s in
          if s.cancelledEarly.remove(id) != nil { return .cancelNow }
          if deadline <= s.now { return .resumeNow }
          s.sleepers[id] = Sleeper(id: id, deadline: deadline, continuation: continuation)
          return .wait
        }
        switch registration {
        case .wait: break
        case .resumeNow: continuation.resume()
        case .cancelNow: continuation.resume(throwing: CancellationError())
        }
      }
    } onCancel: {
      let pending = state.withLock { s -> CheckedContinuation<Void, any Error>? in
        if let sleeper = s.sleepers.removeValue(forKey: id) { return sleeper.continuation }
        s.cancelledEarly.insert(id)          // not yet registered (or already woken: a harmless leftover id)
        return nil
      }
      pending?.resume(throwing: CancellationError())
    }
  }

  /// Moves time forward by `duration`, waking every sleeper whose deadline is reached, in deadline order.
  public func advance(by duration: Swift.Duration) async {
    precondition(duration >= .zero, "TestClock cannot move backwards")
    let target = state.withLock { $0.now.advanced(by: duration) }
    await advance(to: target)
  }

  /// Moves time forward to `target` (no-op if it is in the past).
  public func advance(to target: Instant) async {
    while true {
      let due: Sleeper? = state.withLock { s in
        let next = s.sleepers.values
          .filter { $0.deadline <= target }
          .min { ($0.deadline, $0.id) < ($1.deadline, $1.id) }
        guard let next else { s.now = max(s.now, target); return nil }
        s.sleepers[next.id] = nil
        s.now = max(s.now, next.deadline)
        return next
      }
      guard let due else { return }
      due.continuation.resume()
      for _ in 0..<settleYields { await Task.yield() }
    }
  }

  /// The number of tasks currently sleeping on this clock.
  public var sleeperCount: Int { state.withLock { $0.sleepers.count } }

  /// The earliest pending deadline, or `nil`.
  public var nextDeadline: Instant? { state.withLock { $0.sleepers.values.map(\.deadline).min() } }

  /// Yields until at least `count` sleepers are registered, or `maxYields` is reached.
  /// - Returns: `true` when the count was reached. Tests `#expect` the result instead of assuming it.
  public func waitForSleepers(_ count: Int, maxYields: Int = 100_000) async -> Bool {
    for _ in 0..<maxYields {
      if sleeperCount >= count { return true }
      await Task.yield()
    }
    return sleeperCount >= count
  }

  /// A wall clock tied to this clock: `base` plus the elapsed offset. For `ConnectionStore.Dependencies.wallClock`.
  public func wallClock(base: Date) -> @Sendable () -> Date {
    { [self] in
      let (seconds, attoseconds) = self.now.offset.components
      return base.addingTimeInterval(TimeInterval(seconds) + TimeInterval(attoseconds) / 1e18)
    }
  }
}
