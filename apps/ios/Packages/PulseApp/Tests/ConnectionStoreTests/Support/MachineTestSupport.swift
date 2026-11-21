import Foundation
import PulseKit
@testable import ConnectionStore

/// Shared builders for the `ConnectionMachine` suites.
enum MachineFixtures {
  /// The instant every test measures from.
  static let t0 = ContinuousClock.now
  static let anchorDate = Date(timeIntervalSince1970: 1_795_132_800)
  static let anchor = ConnectionMachine.WallClockAnchor(instant: t0, date: anchorDate)
  static let g1 = Generation(raw: 1)
  static let caps: [ServerCapability] = ["overview", "events"]
  static let decodeError = PulseError.decoding(
    DecodingDiagnostics(operation: .overview, codingPath: "hosts[0]", kind: "keyNotFound"))
  static let watchdog = Timing.sessionTimeout + .seconds(1)

  /// `t0` plus `seconds`.
  static func at(_ seconds: Double) -> ContinuousClock.Instant { t0 + .milliseconds(Int64(seconds * 1000)) }

  /// The wall-clock date for an offset from `t0`.
  static func date(_ seconds: Double) -> Date { anchorDate.addingTimeInterval(seconds) }

  /// A fresh machine for generation `g1`, not yet activated.
  static func fresh(seed: UInt64 = 42, policy: ReconnectPolicy = ReconnectPolicy()) -> ConnectionMachine {
    ConnectionMachine(generation: g1, policy: policy, random: SeededRandomSource(seed: seed), anchor: anchor)
  }

  /// A machine activated at `t0` with its activation handshake in flight.
  static func activated(seed: UInt64 = 42) -> ConnectionMachine {
    var m = fresh(seed: seed)
    _ = m.handle(.activate(g1), now: t0)
    return m
  }

  /// A machine forced into a phase for a single row test (generation `g1`, foreground).
  static func forced(
    status: ConnectionMachine.Status, handshake: ConnectionMachine.HandshakePhase = .compatible,
    stream: ConnectionMachine.StreamPhase = .open, hasData: Bool = true,
    lastHeard: ContinuousClock.Instant? = nil, lastDataAt: ContinuousClock.Instant? = nil,
    lastFailure: ConnectionMachine.Failure? = nil, disconnectAt: ContinuousClock.Instant? = nil,
    lastEventID: String? = nil, lastIdentities: [ViewKind: String] = [:], seed: UInt64 = 42
  ) -> ConnectionMachine {
    var m = activated(seed: seed)
    m.force(
      status: status, handshake: handshake, stream: stream, hasData: hasData, lastHeard: .some(lastHeard),
      lastDataAt: .some(lastDataAt), lastFailure: .some(lastFailure), disconnectAt: .some(disconnectAt),
      lastIdentities: lastIdentities, lastEventID: .some(lastEventID))
    return m
  }

  /// The actions of `effects`, after checking every effect carries `generation`.
  static func actions(_ effects: [ConnectionEffect], generation: Generation = g1) -> [ConnectionEffect.Action] {
    precondition(effects.allSatisfy { $0.generation == generation }, "effect from another generation: \(effects)")
    return effects.map(\.action)
  }

  /// The effects `startHandshake(reason)` emits.
  static func startHandshake(_ reason: ConnectionMachine.HandshakeReason) -> [ConnectionEffect.Action] {
    [.log(.handshakeStart(reason)), .runHandshake, .scheduleTimer(.handshakeWatchdog, after: watchdog)]
  }

  /// The tail of `enterFailure` / `enterIncompatible` at retry attempt 0 (floor 10 s, no jitter).
  static func failureTimers(retry: Duration = Timing.defaultRetryFloor, attempt: Int = 0) -> [ConnectionEffect.Action] {
    [
      .cancelTimer(.stale), .cancelTimer(.readRetry), .cancelTimer(.handshakeWatchdog),
      .log(.retry(trigger: .automatic, attempt: attempt, delay: retry)), .scheduleTimer(.retry, after: retry),
    ]
  }

  static func transition(_ from: String, _ to: String, _ reason: String) -> ConnectionEffect.Action {
    .log(.transition(from: from, to: to, reason: reason))
  }

  static func isDrop(_ action: ConnectionEffect.Action) -> Bool {
    if case .log(.dropped) = action { return true }
    return false
  }
}

/// Drives a machine through time: records armed timers from effects and fires them as time advances.
struct MachineDriver {
  var machine: ConnectionMachine
  private(set) var now: ContinuousClock.Instant
  private(set) var timers: [TimerID: ContinuousClock.Instant] = [:]
  /// Every effect so far, in order.
  private(set) var log: [ConnectionEffect] = []

  init(seed: UInt64 = 42) {
    machine = MachineFixtures.fresh(seed: seed)
    now = MachineFixtures.t0
  }

  var elapsed: Duration { MachineFixtures.t0.duration(to: now) }

  /// Feeds `event` at the current instant and returns its actions.
  @discardableResult
  mutating func send(_ event: ConnectionEvent) -> [ConnectionEffect.Action] {
    let effects = machine.handle(event, now: now)
    log += effects
    for effect in effects where effect.generation == machine.generation {
      switch effect.action {
      case .scheduleTimer(let id, let after): timers[id] = now + after
      case .cancelTimer(let id): timers[id] = nil
      default: break
      }
    }
    return effects.map(\.action)
  }

  /// A result event in the current generation.
  @discardableResult
  mutating func handshake(_ result: HandshakeResult) -> [ConnectionEffect.Action] {
    send(.handshakeCompleted(machine.generation, result))
  }

  @discardableResult
  mutating func read(_ outcome: ReadOutcome, view: ViewKind = .overview) -> [ConnectionEffect.Action] {
    send(.readCompleted(machine.generation, view, outcome))
  }

  @discardableResult
  mutating func signal(_ signal: StreamSignal) -> [ConnectionEffect.Action] {
    send(.stream(machine.generation, signal))
  }

  /// Advances to `instant`, firing every timer due on the way in deadline order.
  /// Returns the timers fired.
  @discardableResult
  mutating func advance(to instant: ContinuousClock.Instant) -> [TimerID] {
    var fired: [TimerID] = []
    while let due = timers.filter({ $0.value <= instant }).min(by: { $0.value < $1.value }) {
      let id = due.key
      now = due.value
      timers[id] = nil
      fired.append(id)
      send(.timerFired(machine.generation, id))
    }
    now = instant
    return fired
  }

  @discardableResult
  mutating func advance(by duration: Duration) -> [TimerID] { advance(to: now + duration) }

  /// Advances until `id` fires, at most `limit` ahead. Returns `false` if it did not fire.
  mutating func advanceUntilFired(_ id: TimerID, limit: Duration = .seconds(600)) -> Bool {
    guard let deadline = timers[id], deadline <= now + limit else { return false }
    return advance(to: deadline).contains(id)
  }

  /// Activation, compatible handshake, stream opened, overview read and a first tick: `live`.
  mutating func goLive(identity: String = "o1") {
    send(.activate(MachineFixtures.g1))
    handshake(.compatible(capabilities: MachineFixtures.caps))
    signal(.opened)
    read(.succeeded(hasETag: true))
    signal(.tick(id: "1:1", LiveTick(identities: ["overview": identity])))
  }
}
