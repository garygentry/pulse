import PulseKit

/// Inputs to `ConnectionMachine.handle(_:now:)`.
enum ConnectionEvent: Sendable, Equatable {
  /// A fresh machine for a newly active server, in the foreground (cold launch, switch, add, post-removal).
  case activate(Generation)
  /// Return to the foreground with a new generation.
  case foreground(Generation)
  /// The scene left the foreground.
  case background
  /// The operator tapped Retry (banner or Diagnostics).
  case operatorRetry
  /// The network path monitor reported a changed, satisfied path.
  case pathChanged
  /// The session request finished.
  case handshakeCompleted(Generation, HandshakeResult)
  /// A current-view read finished: the machine's own home read, or a failure reported by a screen.
  case readCompleted(Generation, ViewKind, ReadOutcome)
  /// A signal from the active `EventStream`.
  case stream(Generation, StreamSignal)
  /// A timer fired.
  case timerFired(Generation, TimerID)

  /// The case name, used as the `reason` of transition logs.
  var name: String {
    switch self {
    case .activate: "activate"
    case .foreground: "foreground"
    case .background: "background"
    case .operatorRetry: "operatorRetry"
    case .pathChanged: "pathChanged"
    case .handshakeCompleted: "handshakeCompleted"
    case .readCompleted: "readCompleted"
    case .stream: "stream"
    case .timerFired: "timerFired"
    }
  }

  /// The generation a result event carries; `nil` for lifecycle and operator events.
  var resultGeneration: Generation? {
    switch self {
    case .handshakeCompleted(let g, _), .readCompleted(let g, _, _), .stream(let g, _), .timerFired(let g, _): g
    case .activate, .foreground, .background, .operatorRetry, .pathChanged: nil
    }
  }
}

/// The classified session result. Built by the executor from `PulseClient.session(announcing:)` and
/// `Compatibility.decide(client:session:)`.
enum HandshakeResult: Sendable, Equatable {
  /// Compatible; the server's capability names (unknown names kept).
  case compatible(capabilities: [ServerCapability])
  /// Incompatible; the side to update.
  case incompatible(IncompatibleSide)
  /// The request failed (any `PulseError`, including `.cancelled`).
  case failed(PulseError)
}

/// The result of a current-view read.
enum ReadOutcome: Sendable, Equatable {
  /// 200 or 304. `hasETag` is `false` only for an overview 200 with no `ETag` (the server is starting).
  case succeeded(hasETag: Bool)
  case failed(PulseError)
}
