import Foundation

/// Reconnect timing for the live stream, and for `ConnectionStore`'s failure-state retry.
///
/// Attempt *n* (counting from 0) waits `uniform(floor, max(floor, min(cap, floor · 2ⁿ)))`. Attempt 0 is exactly
/// `floor`, the server's suggested delay; jitter starts at attempt 1. No sample is ever below `floor`, and a
/// `floor` above `cap` wins.
///
/// Pure value type: no clock, no I/O. Callers pass the random source `inout` and the elapsed time since the
/// disconnect, measured on their injected clock.
public struct ReconnectPolicy: Sendable, Equatable {
  /// The smallest floor the policy accepts. A server `retry:` below it (for example `retry: 0`) is raised to it,
  /// so a reconnect can never spin in a tight loop. It only ever makes a wait longer than the server asked.
  public static let minimumFloor: Duration = .seconds(1)

  /// The server's suggested delay: the last `retry:` seen, or `Timing.defaultRetryFloor` before any.
  /// Every delay is at least this long, even when it is above `cap`.
  public private(set) var floor: Duration

  /// The backoff cap, `Timing.reconnectCap` (60 s). Ignored when `floor` exceeds it.
  public let cap: Duration

  /// The index of the next delay `nextDelay(using:)` returns. 0 after `init` and after `reset()`.
  public private(set) var attempt: Int

  /// Creates a policy. `floor` is clamped up to `minimumFloor`.
  /// - Parameters:
  ///   - floor: The initial floor. Default `Timing.defaultRetryFloor` (10 s).
  ///   - cap: The backoff cap. Default `Timing.reconnectCap` (60 s).
  public init(floor: Duration = Timing.defaultRetryFloor, cap: Duration = Timing.reconnectCap) {
    self.floor = max(floor, Self.minimumFloor)
    self.cap = cap
    self.attempt = 0
  }

  /// Records a server `retry:` value as the new floor, clamped up to `minimumFloor`. It does not change `attempt`.
  public mutating func serverSuggested(_ retry: Duration) {
    floor = max(retry, Self.minimumFloor)
  }

  /// The closed range attempt `n` samples from: `floor ... max(floor, min(cap, floor · 2ⁿ))`.
  /// Computed by doubling with an early stop at `cap`, so a large `n` cannot overflow.
  /// - Precondition: `n >= 0`.
  public func bounds(forAttempt n: Int) -> ClosedRange<Duration> {
    precondition(n >= 0, "ReconnectPolicy: negative attempt")
    var grown = floor
    var doublings = 0
    while doublings < n && grown < cap {
      grown = grown * 2
      doublings += 1
    }
    return floor ... max(floor, min(cap, grown))
  }

  /// Samples the delay for the current attempt from `bounds(forAttempt: attempt)`, uniformly at nanosecond
  /// resolution, then advances `attempt` (saturating at `Int.max`).
  public mutating func nextDelay(using random: inout some RandomNumberGenerator) -> Duration {
    let range = bounds(forAttempt: attempt)
    if attempt < .max { attempt += 1 }
    let low = range.lowerBound.wholeNanoseconds
    let high = range.upperBound.wholeNanoseconds
    guard low < high else { return range.lowerBound }
    return .nanoseconds(Int64.random(in: low ... high, using: &random))
  }

  /// Resets `attempt` to 0. `EventStream` calls it on every successfully decoded tick.
  public mutating func reset() { attempt = 0 }

  /// How much longer a caller must wait, given `elapsed` since the disconnect, before the earliest reconnect
  /// the contract allows: `max(.zero, floor - elapsed)`. Used to bring a reconnect forward.
  public func earliestReconnect(elapsedSinceDisconnect elapsed: Duration) -> Duration {
    max(.zero, floor - elapsed)
  }
}

extension Duration {
  /// The duration in whole nanoseconds, truncating sub-nanosecond attoseconds and saturating at the `Int64` bounds.
  var wholeNanoseconds: Int64 {
    let (seconds, attoseconds) = components
    let (scaled, overflow) = seconds.multipliedReportingOverflow(by: 1_000_000_000)
    if overflow { return seconds < 0 ? .min : .max }
    let (sum, overflow2) = scaled.addingReportingOverflow(attoseconds / 1_000_000_000)
    if overflow2 { return seconds < 0 ? .min : .max }
    return sum
  }

  /// Whole milliseconds, for log fields only.
  var ms: Int64 { wholeNanoseconds / 1_000_000 }
}

/// Measures elapsed time on an injected clock without naming its `Instant` type.
/// `init` opens the `any Clock<Duration>` existential once and captures the start instant.
struct Stopwatch: Sendable {
  private let read: @Sendable () -> Duration

  /// Starts measuring now, on `clock`.
  init(_ clock: any Clock<Duration>) { self.read = Self.start(clock) }

  /// Time since `init`, on the same clock.
  var elapsed: Duration { read() }

  private static func start<C: Clock<Duration>>(_ clock: C) -> @Sendable () -> Duration {
    let started = clock.now
    return { started.duration(to: clock.now) }
  }
}
