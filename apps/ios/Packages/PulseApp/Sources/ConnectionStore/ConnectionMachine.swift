import Foundation
import PulseKit

// MARK: - Public connection state

/// The active server's one public connection state.
public enum ConnectionState: Sendable, Hashable {
  /// First contact in progress, no data. `serverStarting` when the server answered `NOT_READY`.
  case loading(serverStarting: Bool)
  /// Handshake compatible, stream connected and heard from within `Timing.stale`.
  case live(lastHeard: Date)
  /// Data received before, but the stream silent past `Timing.stale`. Data stays visible.
  case stale(lastHeard: Date)
  /// No route, DNS failure, timeout or refused.
  case unreachable
  /// TLS trust failed.
  case certificateNotTrusted
  /// Handshake succeeded but data operations fail, or a non-Pulse/auth response.
  case serverUnhealthy(reason: UnhealthyReason)
  /// Server too old or client too old.
  case incompatible(IncompatibleSide)

  /// `true` for `.incompatible`; monitoring sections render the incompatible state instead of content.
  public var isIncompatible: Bool {
    if case .incompatible = self { return true }
    return false
  }

  /// `true` for unreachable, certificate, unhealthy and incompatible.
  public var isFailure: Bool {
    switch self {
    case .unreachable, .certificateNotTrusted, .serverUnhealthy, .incompatible: true
    case .loading, .live, .stale: false
    }
  }

  /// The last-heard time for live and stale; `nil` otherwise.
  public var lastHeard: Date? {
    switch self {
    case .live(let date), .stale(let date): date
    case .loading, .unreachable, .certificateNotTrusted, .serverUnhealthy, .incompatible: nil
    }
  }
}

/// Why a server is unhealthy.
public enum UnhealthyReason: Sendable, Hashable {
  /// Server-reported bundle failure: its kind (raw string, may be unknown) and message.
  case bundle(kind: String, message: String)
  /// An `ErrorEnvelope` failure: raw code and message.
  case api(code: String, message: String)
  /// A 2xx body that failed to decode.
  case decoding
  /// A 401/403, redirect or non-JSON response.
  case nonPulse
}

// MARK: - Error disposition

/// How a `PulseError` affects the connection.
enum ErrorDisposition: Sendable, Equatable {
  /// `.cancelled`: no state change.
  case ignore
  /// `.notReady`: loading, server starting.
  case serverStarting
  /// `.decoding`: unhealthy plus an immediate handshake.
  case decode
  /// A failure state.
  case failure(ConnectionMachine.FailureKind)
  /// An incompatible outcome.
  case incompatible(IncompatibleSide)
}

// MARK: - Machine

/// The connection reducer for one active server.
///
/// Pure: no I/O, no clock reads, no tasks. Time arrives through `now:` and timers are requested through effects;
/// the only randomness is the injected jitter source used by the failure-retry policy.
struct ConnectionMachine: Sendable {
  // MARK: Public projection

  /// The capabilities from the last compatible handshake in this machine's life, or `nil` before one.
  private(set) var capabilities: [ServerCapability]?
  /// The current generation.
  private(set) var generation: Generation

  // MARK: Internal phase

  /// The status behind `state`.
  private(set) var status: Status
  /// `true` once a current-view read succeeded with data since activation (cleared by `NOT_READY`, no-ETag overview
  /// and incompatibility).
  private(set) var hasData: Bool
  /// When a tick or heartbeat last arrived.
  private(set) var lastHeard: ContinuousClock.Instant?
  /// When a read last succeeded with data (the stale age when nothing has been heard).
  private(set) var lastDataAt: ContinuousClock.Instant?
  /// The error and instant that put the machine in its current failure, or `nil`.
  private(set) var lastFailure: Failure?
  /// When the stream last disconnected (server close or our close on failure); `nil` for a fresh connection.
  private(set) var disconnectAt: ContinuousClock.Instant?
  /// The last SSE `id` seen, sent as `Last-Event-ID`.
  private(set) var lastEventID: String?
  /// The last identity per view.
  private(set) var lastIdentities: [ViewKind: String]
  /// Handshake progress.
  private(set) var handshake: HandshakePhase
  /// Stream progress.
  private(set) var stream: StreamPhase
  /// `false` between `.background` and the next `.foreground`.
  private(set) var isForeground: Bool

  /// The store's own failure-retry policy. Separate from the `ReconnectPolicy` inside `EventStream`, which times the
  /// stream's reconnects; the two share only the floor value (both see the same `retry:`).
  private(set) var policy: ReconnectPolicy
  /// Jitter for `policy.nextDelay(using:)`.
  private var random: any RandomSource
  private let anchor: WallClockAnchor

  /// Failure-retry attempt index: advanced by each sampled retry delay, reset on reaching `live`.
  var reconnectAttempt: Int { policy.attempt }
  /// The server's last `retry:` (default `Timing.defaultRetryFloor`).
  var retryFloor: Duration { policy.floor }

  /// The status behind the public state.
  enum Status: Sendable, Equatable {
    case loading(serverStarting: Bool)
    case live
    case stale
    case failure(FailureKind)
    case incompatible(IncompatibleSide)

    var isFailureOrIncompatible: Bool {
      switch self {
      case .failure, .incompatible: true
      case .loading, .live, .stale: false
      }
    }

    var isFailure: Bool {
      if case .failure = self { return true }
      return false
    }

    var isLoading: Bool {
      if case .loading = self { return true }
      return false
    }
  }

  /// Failure kinds that map onto public states.
  enum FailureKind: Sendable, Equatable {
    case unreachable
    case certificateNotTrusted
    case unhealthy(UnhealthyReason)
  }

  /// A failure and when it happened.
  struct Failure: Sendable, Equatable {
    let error: PulseError
    let at: ContinuousClock.Instant
    /// `Retry-After` from `.server(…, retryAfter:)`, used as an extra floor for the next retry.
    let retryAfter: Duration?
  }

  /// Why a handshake is running; decides what a compatible result does.
  enum HandshakeReason: Sendable, Equatable { case activation, foreground, retry, operatorRetry, decodeCheck }

  /// Handshake progress within the current generation.
  enum HandshakePhase: Sendable, Equatable {
    case none
    case inFlight(HandshakeReason)
    /// Compatible in this generation; reads and the stream may proceed.
    case compatible
  }

  /// Stream progress within the current generation.
  enum StreamPhase: Sendable, Equatable, CaseIterable {
    /// No `EventStream` instance held.
    case closed
    /// `.openStream` issued; waiting for `.opened`.
    case connecting
    /// Headers arrived.
    case open
    /// The held instance yielded `.closed(.serverClosed)` or `.closed(.failed(_))` with no later `.opened`; it is
    /// backing off and reconnects itself. It is never replaced in this phase.
    case reconnecting
    /// Waiting for `TimerID.streamOpen` before issuing `.openStream`.
    case pendingOpen
  }

  /// Maps monotonic instants to the wall-clock `Date`s carried by `ConnectionState`.
  struct WallClockAnchor: Sendable, Equatable {
    let instant: ContinuousClock.Instant
    let date: Date
    func date(for instant: ContinuousClock.Instant) -> Date {
      let d = self.instant.duration(to: instant)
      return date.addingTimeInterval(Double(d.components.seconds) + Double(d.components.attoseconds) * 1e-18)
    }
  }

  /// A fresh machine. It does nothing until `.activate`.
  /// - Parameters:
  ///   - generation: the generation `.activate` will carry.
  ///   - policy: the failure-retry policy, normally `ReconnectPolicy()` (10 s floor, 60 s cap).
  ///   - random: the jitter source; injected so tests are deterministic.
  ///   - anchor: instant/date pair for projecting `lastHeard` into `Date`.
  init(generation: Generation, policy: ReconnectPolicy, random: any RandomSource, anchor: WallClockAnchor) {
    self.capabilities = nil
    self.generation = generation
    self.status = .loading(serverStarting: false)
    self.hasData = false
    self.lastHeard = nil
    self.lastDataAt = nil
    self.lastFailure = nil
    self.disconnectAt = nil
    self.lastEventID = nil
    self.lastIdentities = [:]
    self.handshake = .none
    self.stream = .closed
    self.isForeground = true
    self.policy = policy
    self.random = random
    self.anchor = anchor
  }

  // MARK: Projection

  /// The one public state, projected from `status` and the phase fields.
  var state: ConnectionState {
    switch status {
    case .loading(let starting): .loading(serverStarting: starting)
    case .live: .live(lastHeard: anchor.date(for: lastHeard ?? lastDataAt ?? anchor.instant))
    case .stale: .stale(lastHeard: anchor.date(for: lastHeard ?? lastDataAt ?? anchor.instant))
    case .failure(.unreachable): .unreachable
    case .failure(.certificateNotTrusted): .certificateNotTrusted
    case .failure(.unhealthy(let reason)): .serverUnhealthy(reason: reason)
    case .incompatible(let side): .incompatible(side)
    }
  }

  /// `state`'s case name without associated values. Used for transition logs and `stateSince`.
  var stateKind: String {
    switch status {
    case .loading: "loading"
    case .live: "live"
    case .stale: "stale"
    case .failure(.unreachable): "unreachable"
    case .failure(.certificateNotTrusted): "certificateNotTrusted"
    case .failure(.unhealthy): "serverUnhealthy"
    case .incompatible: "incompatible"
    }
  }

  // MARK: Reducer

  /// Applies one event and returns the effects to run, in order.
  mutating func handle(_ event: ConnectionEvent, now: ContinuousClock.Instant) -> [ConnectionEffect] {
    let kindBefore = stateKind

    // D1: a result from another generation, or delivered in the background, changes nothing.
    if let g = event.resultGeneration {
      if g != generation {
        return [effect(.log(.dropped("\(event.name) generation=\(g) current=\(generation)")))]
      }
      if !isForeground {
        return [effect(.log(.dropped("\(event.name) background")))]
      }
    }

    var step = Step(now: now)
    switch event {
    case .activate(let g): activate(g, &step)
    case .foreground(let g): foreground(g, &step)
    case .background: background(&step)
    case .operatorRetry: operatorRetry(&step)
    case .pathChanged: pathChanged(&step)
    case .handshakeCompleted(_, let result): handshakeCompleted(result, event: event, &step)
    case .readCompleted(_, let view, let outcome): readCompleted(view, outcome, event: event, &step)
    case .stream(_, let signal): streamSignal(signal, event: event, &step)
    case .timerFired(_, let id): timerFired(id, &step)
    }

    let kindAfter = stateKind
    if kindAfter != kindBefore {
      step.actions.append(.log(.transition(from: kindBefore, to: kindAfter, reason: event.name)))
    }
    return step.actions.map(effect)
  }

  /// Effects accumulated while handling one event.
  private struct Step {
    let now: ContinuousClock.Instant
    var actions: [ConnectionEffect.Action] = []
    mutating func append(_ action: ConnectionEffect.Action) { actions.append(action) }
  }

  private func effect(_ action: ConnectionEffect.Action) -> ConnectionEffect {
    ConnectionEffect(generation: generation, action: action)
  }

  // MARK: Lifecycle and operator events

  /// A1.
  private mutating func activate(_ g: Generation, _ step: inout Step) {
    generation = g
    status = .loading(serverStarting: false)
    hasData = false
    lastHeard = nil
    lastDataAt = nil
    lastFailure = nil
    disconnectAt = nil
    lastEventID = nil
    lastIdentities = [:]
    policy.reset()
    policy.serverSuggested(Timing.defaultRetryFloor)
    stream = .closed
    isForeground = true
    startHandshake(.activation, &step)
  }

  /// A2.
  private mutating func foreground(_ g: Generation, _ step: inout Step) {
    if !hasData {
      status = .loading(serverStarting: false)
    } else if status == .live, let heard = lastHeard, heard.duration(to: step.now) >= Timing.stale {
      status = .stale
    }
    generation = g
    isForeground = true
    disconnectAt = nil
    stream = .closed
    startHandshake(.foreground, &step)
  }

  /// B1.
  private mutating func background(_ step: inout Step) {
    isForeground = false
    handshake = .none
    stream = .closed
    disconnectAt = nil
    step.append(.closeStream)
    for id in TimerID.allCases { step.append(.cancelTimer(id)) }
  }

  /// C4.
  private mutating func operatorRetry(_ step: inout Step) {
    guard isForeground else { return }
    if !hasData, !isIncompatible { status = .loading(serverStarting: false) }
    step.append(.cancelTimer(.retry))
    step.append(.log(.retry(trigger: .operator, attempt: policy.attempt, delay: .zero)))
    startHandshake(.operatorRetry, &step)
    if stream == .reconnecting { step.append(.bringStreamReconnectForward) }
  }

  /// P1.
  private mutating func pathChanged(_ step: inout Step) {
    guard isForeground else { return }
    if status.isFailureOrIncompatible, let failure = lastFailure {
      let wait = policy.earliestReconnect(elapsedSinceDisconnect: failure.at.duration(to: step.now))
      step.append(.scheduleTimer(.retry, after: wait))
    }
    if stream == .reconnecting { step.append(.bringStreamReconnectForward) }
  }

  // MARK: Handshake results

  private mutating func handshakeCompleted(_ result: HandshakeResult, event: ConnectionEvent, _ step: inout Step) {
    guard case .inFlight(let reason) = handshake else {
      step.append(.log(.dropped("\(event.name) no handshake in flight")))
      return
    }
    switch result {
    case .compatible(let caps) where reason == .decodeCheck:
      // H1d: the decode was not a version change; recovery follows the normal retry.
      handshake = .none
      capabilities = caps
      step.append(.cancelTimer(.handshakeWatchdog))
      step.append(.log(.handshakeOutcome("compatible")))
      let delay = retryDelay(&step)
      step.append(.scheduleTimer(.retry, after: delay))

    case .compatible(let caps):
      // H1.
      if status.isFailureOrIncompatible {
        status = hasData && (lastHeard ?? lastDataAt) != nil ? .stale : .loading(serverStarting: false)
      }
      handshake = .compatible
      capabilities = caps
      lastFailure = nil
      step.append(.cancelTimer(.handshakeWatchdog))
      step.append(.cancelTimer(.retry))
      step.append(.log(.handshakeOutcome("compatible")))
      step.append(.fetch(.overview))
      openOrDeferStream(&step)
      if reason == .operatorRetry { step.append(.notifyViewsChanged(Set(ViewKind.allCases))) }

    case .incompatible(let side):
      // H2.
      step.append(.cancelTimer(.handshakeWatchdog))
      step.append(.log(.handshakeOutcome(side == .updateApp ? "client-too-old" : "server-too-old")))
      enterIncompatible(side, &step)

    case .failed(let error):
      switch Self.disposition(of: error) {
      case .ignore:
        // H3: only our own cancellation produces it; a watchdog expiry is handled by T5.
        handshake = .none
      case .serverStarting:
        // H4.
        status = .loading(serverStarting: true)
        handshake = .none
        step.append(.cancelTimer(.handshakeWatchdog))
        let delay = retryDelay(&step)
        step.append(.scheduleTimer(.retry, after: delay))
      case .decode:
        // H5: a session decode failure is unhealthy, without a further immediate handshake.
        step.append(.cancelTimer(.handshakeWatchdog))
        step.append(.log(.handshakeOutcome(Self.caseName(of: error))))
        enterFailure(.unhealthy(.decoding), error, &step)
      case .failure(let kind):
        // H5.
        step.append(.cancelTimer(.handshakeWatchdog))
        step.append(.log(.handshakeOutcome(Self.caseName(of: error))))
        enterFailure(kind, error, &step)
      case .incompatible(let side):
        // H5 (listed for totality; `PulseClient` never raises it).
        step.append(.cancelTimer(.handshakeWatchdog))
        step.append(.log(.handshakeOutcome(Self.caseName(of: error))))
        enterIncompatible(side, &step)
      }
    }
  }

  // MARK: Read results

  private mutating func readCompleted(
    _ view: ViewKind, _ outcome: ReadOutcome, event: ConnectionEvent, _ step: inout Step
  ) {
    guard handshake == .compatible, !status.isFailureOrIncompatible else {
      step.append(.log(.dropped("\(event.name) not reading")))
      return
    }
    switch outcome {
    case .succeeded(let hasETag) where hasETag || view != .overview:
      // R1.
      if status.isLoading {
        if heardRecently(at: step.now) {
          status = .live
          policy.reset()
        } else {
          status = .loading(serverStarting: false)
        }
      }
      hasData = true
      lastDataAt = step.now
      step.append(.cancelTimer(.readRetry))

    case .succeeded:
      // R2: an overview without an ETag means the server is starting; never unhealthy.
      serverStartingRead(&step)

    case .failed(let error):
      switch Self.disposition(of: error) {
      case .ignore: break  // R4
      case .serverStarting: serverStartingRead(&step)  // R3
      case .decode:
        // D3.
        enterFailure(.unhealthy(.decoding), error, scheduleRetry: false, &step)
        startHandshake(.decodeCheck, &step)
      case .failure(let kind): enterFailure(kind, error, &step)  // R5
      case .incompatible(let side): enterIncompatible(side, &step)  // R5 (totality)
      }
    }
  }

  /// R2 and R3.
  private mutating func serverStartingRead(_ step: inout Step) {
    status = .loading(serverStarting: true)
    hasData = false
    let delay = retryDelay(&step)
    step.append(.scheduleTimer(.readRetry, after: delay))
  }

  // MARK: Stream signals

  private mutating func streamSignal(_ signal: StreamSignal, event: ConnectionEvent, _ step: inout Step) {
    guard stream != .closed, stream != .pendingOpen else {
      step.append(.log(.dropped("\(event.name) no stream held")))
      return
    }
    switch signal {
    case .opened:
      // S1: the stale clock starts when the stream opens.
      stream = .open
      step.append(.scheduleTimer(.stale, after: Timing.stale))

    case .tick(let id, let tick):
      // S2.
      let before = status
      heard(&step)
      lastEventID = id ?? lastEventID
      var changed: Set<ViewKind> = []
      for view in ViewKind.allCases {
        guard let identity = tick.identity(of: view) else { continue }
        if lastIdentities[view] != identity {
          changed.insert(view)
          lastIdentities[view] = identity
        }
      }
      if !changed.isEmpty { step.append(.notifyViewsChanged(changed)) }
      if before == .loading(serverStarting: true) {
        step.append(.cancelTimer(.readRetry))
        step.append(.fetch(.overview))
      }

    case .heartbeat:
      // S3: keep-alives count as heard.
      heard(&step)

    case .retry(let floor):
      // S4.
      policy.serverSuggested(floor)

    case .closed(.serverClosed), .closed(.failed(.unreachable(.lost))):
      // S5, S6: a disconnect, not proof the server is down. The stale timer stays armed.
      stream = .reconnecting
      disconnectAt = step.now

    case .closed(.failed(.decoding(let diagnostics))):
      // S7: as D3; the instance is kept and reconnects itself.
      stream = .reconnecting
      disconnectAt = step.now
      enterFailure(.unhealthy(.decoding), .decoding(diagnostics), scheduleRetry: false, &step)
      startHandshake(.decodeCheck, &step)

    case .closed(.failed(.cancelled)), .closed(.cancelled):
      // S8.
      stream = .closed

    case .closed(.failed(let error)):
      // S9: a later failed reconnect attempt of the same instance does not re-arm the retry.
      stream = .reconnecting
      disconnectAt = step.now
      guard !status.isFailure else { return }
      switch Self.disposition(of: error) {
      case .failure(let kind): enterFailure(kind, error, &step)
      case .incompatible(let side): enterIncompatible(side, &step)
      case .ignore, .serverStarting, .decode: break
      }
    }
  }

  /// The shared part of S2 and S3: the status update and `markHeard()`.
  private mutating func heard(_ step: inout Step) {
    stream = .open
    if hasData, status.isLoading || status == .stale {
      status = .live
      policy.reset()
    }
    lastHeard = step.now
    step.append(.scheduleTimer(.stale, after: Timing.stale))
  }

  // MARK: Timers

  private mutating func timerFired(_ id: TimerID, _ step: inout Step) {
    switch id {
    case .stale:
      switch status {
      case .live: status = .stale  // T1
      case .loading where hasData: status = .stale  // T1a
      case .loading: step.append(.scheduleTimer(.stale, after: Timing.stale))  // T1b
      case .stale, .failure, .incompatible: break  // T1c
      }
    case .retry:
      // T2.
      let serverStartingIdle = status == .loading(serverStarting: true) && handshake == .none
      if status.isFailureOrIncompatible || serverStartingIdle { startHandshake(.retry, &step) }
    case .readRetry:
      // T3.
      if handshake == .compatible, status == .loading(serverStarting: true) { step.append(.fetch(.overview)) }
    case .streamOpen:
      // T4.
      if handshake == .compatible, stream == .pendingOpen {
        stream = .connecting
        step.append(.openStream(lastEventID: lastEventID))
      }
    case .handshakeWatchdog:
      // T5.
      if case .inFlight = handshake {
        step.append(.cancelHandshake)
        step.append(.log(.handshakeOutcome("timeout")))
        enterFailure(.unreachable, .timeout, &step)
      }
    }
  }

  // MARK: Helpers

  private var isIncompatible: Bool {
    if case .incompatible = status { return true }
    return false
  }

  /// The stream is open and was heard from within `Timing.stale`.
  private func heardRecently(at now: ContinuousClock.Instant) -> Bool {
    guard stream == .open, let heard = lastHeard else { return false }
    return heard.duration(to: now) < Timing.stale
  }

  private mutating func enterFailure(
    _ kind: FailureKind, _ error: PulseError, scheduleRetry: Bool = true, _ step: inout Step
  ) {
    status = .failure(kind)
    handshake = .none
    lastFailure = Failure(error: error, at: step.now, retryAfter: Self.retryAfter(of: error))
    if stream == .pendingOpen {
      stream = .closed
      step.append(.cancelTimer(.streamOpen))
    }
    cancelFailureTimers(scheduleRetry: scheduleRetry, &step)
  }

  private mutating func enterIncompatible(_ side: IncompatibleSide, _ step: inout Step) {
    status = .incompatible(side)
    handshake = .none
    lastFailure = Failure(
      error: .incompatible(side == .updateApp ? .clientTooOld : .serverTooOld), at: step.now, retryAfter: nil)
    hasData = false
    lastIdentities = [:]
    if stream != .closed {
      if stream != .reconnecting { disconnectAt = step.now }
      stream = .closed
      step.append(.cancelTimer(.streamOpen))
      step.append(.closeStream)
    }
    cancelFailureTimers(scheduleRetry: true, &step)
  }

  private mutating func cancelFailureTimers(scheduleRetry: Bool, _ step: inout Step) {
    step.append(.cancelTimer(.stale))
    step.append(.cancelTimer(.readRetry))
    step.append(.cancelTimer(.handshakeWatchdog))
    if scheduleRetry {
      let delay = retryDelay(&step)
      step.append(.scheduleTimer(.retry, after: delay))
    }
  }

  /// Samples the next failure-retry delay, at least any `Retry-After`, and logs it.
  private mutating func retryDelay(_ step: inout Step) -> Duration {
    let attempt = policy.attempt
    var generator = OpenedRandom(base: random)
    let sampled = policy.nextDelay(using: &generator)
    random = generator.base
    let delay = max(sampled, lastFailure?.retryAfter ?? .zero)
    step.append(.log(.retry(trigger: .automatic, attempt: attempt, delay: delay)))
    return delay
  }

  private mutating func startHandshake(_ reason: HandshakeReason, _ step: inout Step) {
    handshake = .inFlight(reason)
    step.append(.log(.handshakeStart(reason)))
    step.append(.runHandshake)
    step.append(.scheduleTimer(.handshakeWatchdog, after: Timing.sessionTimeout + .seconds(1)))
  }

  private mutating func openOrDeferStream(_ step: inout Step) {
    switch stream {
    case .reconnecting:
      step.append(.bringStreamReconnectForward)
    case .open, .connecting, .pendingOpen:
      break
    case .closed:
      if let d = disconnectAt {
        let wait = policy.earliestReconnect(elapsedSinceDisconnect: d.duration(to: step.now))
        if wait > .zero {
          stream = .pendingOpen
          step.append(.scheduleTimer(.streamOpen, after: wait))
          return
        }
      }
      stream = .connecting
      step.append(.openStream(lastEventID: lastEventID))
    }
  }

  // MARK: Error mapping

  /// The disposition of `error`. Total over `PulseError`.
  static func disposition(of error: PulseError) -> ErrorDisposition {
    switch error {
    case .cancelled: .ignore
    case .notReady: .serverStarting
    case .unreachable, .timeout: .failure(.unreachable)
    case .certificateUntrusted: .failure(.certificateNotTrusted)
    case .nonPulse: .failure(.unhealthy(.nonPulse))
    case .server(_, let code, let message, _, _): .failure(.unhealthy(.api(code: code.rawValue, message: message)))
    case .bundle(let kind, let message): .failure(.unhealthy(.bundle(kind: kind.rawValue, message: message)))
    case .decoding: .decode
    case .incompatible(let outcome): .incompatible(outcome.sideToUpdate ?? .updateServer)
    }
  }

  /// A value-free case name for `handshake.outcome` logs.
  static func caseName(of error: PulseError) -> String {
    switch error {
    case .unreachable: "unreachable"
    case .timeout: "timeout"
    case .certificateUntrusted: "certificateUntrusted"
    case .nonPulse: "nonPulse"
    case .notReady: "notReady"
    case .server: "server"
    case .bundle: "bundle"
    case .decoding: "decoding"
    case .incompatible: "incompatible"
    case .cancelled: "cancelled"
    }
  }

  private static func retryAfter(of error: PulseError) -> Duration? {
    if case .server(_, _, _, let retryAfter, _) = error { return retryAfter }
    return nil
  }
}

/// Opens the `any RandomSource` existential so it can be passed `inout` to `ReconnectPolicy.nextDelay(using:)`.
private struct OpenedRandom: RandomNumberGenerator {
  var base: any RandomSource
  mutating func next() -> UInt64 { base.next() }
}

#if DEBUG
extension ConnectionMachine {
  /// Every stored field except the jitter source, for equality checks in tests.
  struct Snapshot: Equatable {
    let capabilities: [ServerCapability]?
    let generation: Generation
    let status: Status
    let hasData: Bool
    let lastHeard: ContinuousClock.Instant?
    let lastDataAt: ContinuousClock.Instant?
    let lastFailure: Failure?
    let disconnectAt: ContinuousClock.Instant?
    let lastEventID: String?
    let lastIdentities: [ViewKind: String]
    let handshake: HandshakePhase
    let stream: StreamPhase
    let isForeground: Bool
    let policy: ReconnectPolicy
  }

  var snapshot: Snapshot {
    Snapshot(
      capabilities: capabilities, generation: generation, status: status, hasData: hasData, lastHeard: lastHeard,
      lastDataAt: lastDataAt, lastFailure: lastFailure, disconnectAt: disconnectAt, lastEventID: lastEventID,
      lastIdentities: lastIdentities, handshake: handshake, stream: stream, isForeground: isForeground,
      policy: policy)
  }

  /// Places the machine in an arbitrary phase, so tests can start a row from any combination.
  mutating func force(
    status: Status? = nil, handshake: HandshakePhase? = nil, stream: StreamPhase? = nil, hasData: Bool? = nil,
    lastHeard: ContinuousClock.Instant?? = nil, lastDataAt: ContinuousClock.Instant?? = nil,
    lastFailure: Failure?? = nil, disconnectAt: ContinuousClock.Instant?? = nil, isForeground: Bool? = nil,
    lastIdentities: [ViewKind: String]? = nil, lastEventID: String?? = nil
  ) {
    if let status { self.status = status }
    if let handshake { self.handshake = handshake }
    if let stream { self.stream = stream }
    if let hasData { self.hasData = hasData }
    if let lastHeard { self.lastHeard = lastHeard }
    if let lastDataAt { self.lastDataAt = lastDataAt }
    if let lastFailure { self.lastFailure = lastFailure }
    if let disconnectAt { self.disconnectAt = disconnectAt }
    if let isForeground { self.isForeground = isForeground }
    if let lastIdentities { self.lastIdentities = lastIdentities }
    if let lastEventID { self.lastEventID = lastEventID }
  }
}
#endif
