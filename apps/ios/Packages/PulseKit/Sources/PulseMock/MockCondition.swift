import PulseKit

/// Conditions `PulseMock` can simulate.
public enum MockCondition: Sendable, Hashable {
  /// Fixtures as recorded.
  case normal
  /// 503 `NOT_READY` on views, overview 200 without ETag, stream of heartbeats only.
  case notReady
  /// Stream open, no bytes at all (stale).
  case silent
  /// Listener stopped; connections refused.
  case unreachable
  /// 503 bundle-error fixture on every view.
  case unhealthy
  /// Session from the `handshake/*` fixture for that side.
  case incompatible(Compatibility)
  /// Close the open stream now (one-shot), then behave as `.normal`.
  case displaceStream
  /// 200 `text/html` on every route.
  case nonPulse
}

/// Stable names for `MockCondition`, used by `pulse-mock --condition` and its interactive prompt. camelCase to match
/// the Swift cases.
extension MockCondition {
  /// `normal`, `notReady`, `silent`, `unreachable`, `unhealthy`, `incompatible.serverTooOld`,
  /// `incompatible.clientTooOld`, `displaceStream`, `nonPulse`. `.incompatible(.compatible)` is named `normal`.
  public var name: String {
    switch self {
    case .normal, .incompatible(.compatible): "normal"
    case .notReady: "notReady"
    case .silent: "silent"
    case .unreachable: "unreachable"
    case .unhealthy: "unhealthy"
    case .incompatible(.serverTooOld): "incompatible.serverTooOld"
    case .incompatible(.clientTooOld): "incompatible.clientTooOld"
    case .displaceStream: "displaceStream"
    case .nonPulse: "nonPulse"
    }
  }

  /// Parses `name`; `nil` for anything else (case-sensitive).
  public init?(name: String) {
    guard let match = Self.allNamed.first(where: { $0.name == name }) else { return nil }
    self = match
  }

  /// Every named condition, in the order of `name`'s list.
  public static let allNamed: [MockCondition] = [
    .normal, .notReady, .silent, .unreachable, .unhealthy,
    .incompatible(.serverTooOld), .incompatible(.clientTooOld), .displaceStream, .nonPulse,
  ]

  /// The condition requests are answered under. `.incompatible(.compatible)` is exactly `.normal`, and a pending
  /// `.displaceStream` answers as `.normal` (its only effect is on open streams).
  var effective: MockCondition {
    switch self {
    case .incompatible(.compatible), .displaceStream: .normal
    default: self
    }
  }

  /// Whether `emitTick` writes to open streams under this condition.
  var emitsTicks: Bool {
    switch effective {
    case .normal, .unhealthy, .incompatible: true
    case .notReady, .silent, .unreachable, .nonPulse, .displaceStream: false
    }
  }

  /// Whether open streams receive timed heartbeats under this condition.
  var sendsHeartbeats: Bool {
    switch effective {
    case .silent, .unreachable, .nonPulse: false
    default: true
    }
  }

  /// Whether setting this condition ends every open stream.
  var endsOpenStreams: Bool {
    switch self {
    case .incompatible(.serverTooOld), .incompatible(.clientTooOld), .displaceStream, .nonPulse: true
    default: false
    }
  }
}
