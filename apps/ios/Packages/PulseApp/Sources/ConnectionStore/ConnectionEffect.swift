import PulseKit

/// A monotonically increasing epoch. `ConnectionStore` bumps it on every server switch (new machine), foreground
/// return and removal of the active server. Every effect carries the generation it was issued in; every result event
/// carries the generation of the effect that produced it; the machine drops a result whose generation is not current,
/// so nothing from a previous server or a previous foreground session is ever applied.
struct Generation: Hashable, Sendable, Comparable, CustomStringConvertible {
  let raw: UInt64
  static let initial = Generation(raw: 0)
  func next() -> Generation { Generation(raw: raw &+ 1) }
  static func < (a: Generation, b: Generation) -> Bool { a.raw < b.raw }
  var description: String { String(raw) }
}

/// The machine's timers. At most one of each is armed; scheduling an armed timer replaces it.
enum TimerID: String, Hashable, Sendable, CaseIterable {
  /// Liveness: no tick and no heartbeat for `Timing.stale`.
  case stale
  /// Automatic retry from a failure state: re-runs the handshake.
  case retry
  /// Re-reads the home view while the server is starting (`NOT_READY`, overview without ETag).
  case readRetry
  /// Delays a stream open until `disconnectAt + floor`.
  case streamOpen
  /// Bounds an unanswered handshake.
  case handshakeWatchdog
}

/// One instruction for the executor. Every effect carries the generation it was issued in; the executor
/// ignores effects from a generation that is no longer current.
struct ConnectionEffect: Sendable, Equatable {
  let generation: Generation
  let action: Action

  enum Action: Sendable, Equatable {
    /// Run the session request (cancelling any handshake already in flight).
    case runHandshake
    /// Cancel the in-flight session request (watchdog expiry).
    case cancelHandshake
    /// Read a current view (the foundation reads only `.overview`).
    case fetch(ViewKind)
    /// Create a fresh `EventStream` resuming from `lastEventID` and start it. Issued only when no instance is held
    /// (after activation, return to foreground, or an explicit close); never to replace an instance that is
    /// reconnecting. The executor awaits closing any previous instance first.
    case openStream(lastEventID: String?)
    /// Close the stream for good and drop it (background and incompatibility only; switch and removal close it
    /// through deactivation).
    case closeStream
    /// Ask the held `EventStream` to bring a pending reconnect forward to the earliest moment its floor allows.
    case bringStreamReconnectForward
    /// Arm (or replace) a timer.
    case scheduleTimer(TimerID, after: Duration)
    /// Disarm a timer; a no-op if not armed.
    case cancelTimer(TimerID)
    /// Tell `identityChanged(_:)` subscribers that these views changed.
    case notifyViewsChanged(Set<ViewKind>)
    /// Write a structured log entry.
    case log(ConnectionLogEvent)
  }
}

/// Structured log events the machine emits; the executor adds the `ServerID` and writes them.
enum ConnectionLogEvent: Sendable, Equatable {
  /// The public state's kind changed (`ConnectionMachine.stateKind`); `reason` is the `ConnectionEvent` case name
  /// that caused it (`activate`, `handshakeCompleted`, `timerFired`, …). Written as `state.transition`.
  case transition(from: String, to: String, reason: String)
  /// A handshake request was issued. Written as `handshake.start`.
  case handshakeStart(ConnectionMachine.HandshakeReason)
  /// A handshake finished with this outcome name (`compatible`, `server-too-old`, …, or the `PulseError` case name).
  /// Written as `handshake.outcome`.
  case handshakeOutcome(String)
  /// A retry was scheduled (`automatic`, with the store policy's attempt index and sampled delay) or run now by the
  /// operator (`operator`, delay zero). Written as `connection.retry`.
  case retry(trigger: RetryTrigger, attempt: Int, delay: Duration)
  /// A result event was dropped (stale generation, background, or wrong phase). Not written to the log; kept as an
  /// effect so tests can assert the drop rule.
  case dropped(String)

  /// The `trigger` field of `connection.retry`.
  enum RetryTrigger: String, Sendable, Equatable { case `operator`, automatic }
}
