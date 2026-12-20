import CoreFoundation
import Foundation
import GlanceCore
import PulseKit

/// Notification action identifiers. The notification categories themselves are unchanged.
public enum GlanceActionID: String, CaseIterable, Sendable {
  /// Acknowledge the alert. Runs without unlocking the device.
  case ack = "PULSE_ACK"
  /// Silence the alert for one hour, with a typed reason. Requires an unlocked device.
  case silence1h = "PULSE_SILENCE_1H"
  /// Silence the alert for four hours, with a typed reason. Requires an unlocked device.
  case silence4h = "PULSE_SILENCE_4H"
  /// Silence the alert for twenty-four hours, with a typed reason. Requires an unlocked device.
  case silence24h = "PULSE_SILENCE_24H"

  /// 1 h, 4 h, 24 h; nil for `.ack`.
  public var silenceDuration: Duration? {
    switch self {
    case .ack: nil
    case .silence1h: .seconds(3_600)
    case .silence4h: .seconds(14_400)
    case .silence24h: .seconds(86_400)
    }
  }

  /// The write kind for the in-flight gate, the retry and the notice.
  public var writeKind: AlertWriteKind { self == .ack ? .ack : .silence }
}

/// The userInfo key and version of a Glance failure or timeout notice.
public enum GlanceNoticeKey {
  /// The top-level userInfo key holding the notice dictionary.
  public static let root = "pulseGlance"
  /// The only notice format version this build reads and writes.
  public static let version = 1
}

/// The decoded `pulseGlance` userInfo of a failure or timeout notice. Every field is untrusted until validated by
/// `init?(userInfo:)`.
public struct GlanceNoticeInfo: Sendable, Equatable {
  /// The server the failed write went to.
  public var server: GlanceServerKey
  /// The alert's fingerprint (16 lowercase hex characters).
  public var fingerprint: String
  /// The idempotency key of the failed attempt, reused by the retry from alert detail.
  public var retryKey: IdempotencyKey
  /// The write that failed: `.ack` or `.silence`.
  public var action: AlertWriteKind

  /// Memberwise.
  public init(server: GlanceServerKey, fingerprint: String, retryKey: IdempotencyKey, action: AlertWriteKind) {
    self.server = server
    self.fingerprint = fingerprint
    self.retryKey = retryKey
    self.action = action
  }

  /// Nil when any value fails validation. Unknown extra keys are ignored. Never traps.
  public init?(userInfo: [AnyHashable: Any]) {
    guard let root = userInfo[GlanceNoticeKey.root] as? [String: Any] else { return nil }
    guard let v = root["v"] as? NSNumber,
          CFGetTypeID(v) != CFBooleanGetTypeID(),
          !CFNumberIsFloatType(v),
          v.intValue == GlanceNoticeKey.version
    else { return nil }
    guard let serverString = root["server"] as? String,
          let server = GlanceServerKey(validating: serverString)
    else { return nil }
    guard let fingerprint = root["fingerprint"] as? String, PushLimits.isFingerprint(fingerprint) else { return nil }
    guard let keyString = root["retryKey"] as? String,
          let retryKey = IdempotencyKey(validating: keyString)
    else { return nil }
    guard let actionString = root["action"] as? String,
          let action = AlertWriteKind(rawValue: actionString),
          action == .ack || action == .silence
    else { return nil }
    self.init(server: server, fingerprint: fingerprint, retryKey: retryKey, action: action)
  }

  /// The `pulseGlance` dictionary. Plain `String`/`Int` values, so it is a valid JSON object.
  public var userInfo: [AnyHashable: Any] {
    [GlanceNoticeKey.root: ["v": GlanceNoticeKey.version, "server": server.description, "fingerprint": fingerprint,
                            "retryKey": retryKey.rawValue, "action": action.rawValue] as [String: Any]]
  }
}
