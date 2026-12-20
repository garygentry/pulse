#if DEBUG
import Foundation
import PulseKit

/// The `-PulseDebugWrites` request. Debug only.
public struct DebugWritesMode: Sendable, Equatable {
  /// Write availability the mock reports in the session `device` block.
  public enum Availability: Sendable, Equatable {
    /// `device.writes = {ack: true, silence: true}`, `denial: null`.
    case available
    /// Both writes false, `denial` = this code. `.capabilityFalse` also removes `writes` from capabilities.
    case denied(DeviceWriteDenialCode)
    /// The mock omits the `device` block although `X-Pulse-Device` was sent (the client reads this as "credential not
    /// received"). Spelled `denied:credential-not-received`.
    case deviceBlockOmitted
  }

  /// Nil when no valid availability value was given (the mock keeps its own default).
  public var availability: Availability?
  /// Added before every mutation response, 0...60000 ms. Nil leaves the mock's latency unchanged.
  public var latency: Duration?
  /// True when neither member is set.
  public var isEmpty: Bool { availability == nil && latency == nil }

  /// Memberwise initialiser.
  public init(availability: Availability? = nil, latency: Duration? = nil) {
    self.availability = availability
    self.latency = latency
  }
}

/// The `-PulseDebugInjectAction` request. Debug only.
public struct DebugActionInjection: Sendable, Equatable {
  /// The notification action identifiers this flag accepts. A literal copy of the Glance action identifiers
  /// (DebugSupport cannot import Glance); a parity test in GlanceTests pins the two equal.
  public static let knownActions: [String] = ["PULSE_ACK", "PULSE_SILENCE_1H", "PULSE_SILENCE_4H", "PULSE_SILENCE_24H"]
  /// Upper bound on `text`, in UTF-8 bytes. Above the rationale's 504-byte bound on purpose, so a test can drive the
  /// "rationale too long" refusal.
  public static let maxTextBytes = 2048
  /// A push-payload scenario name (`^[a-z0-9-]{1,64}$`); membership in `index.json` is checked at injection.
  public let fixture: String
  /// One of `knownActions`.
  public let actionIdentifier: String
  /// The text-input reply (`userText`), or nil. Never starts with `-` (it would read as the next flag).
  public let text: String?

  /// Memberwise initialiser.
  public init(fixture: String, actionIdentifier: String, text: String?) {
    self.fixture = fixture
    self.actionIdentifier = actionIdentifier
    self.text = text
  }

  /// True when `text` holds no control character other than "\n" and is at most `maxTextBytes` UTF-8 bytes.
  static func isValidText(_ text: String) -> Bool {
    guard text.utf8.count <= maxTextBytes else { return false }
    return text.unicodeScalars.allSatisfy { $0 == "\n" || $0.properties.generalCategory != .control }
  }
}
#endif
