import Foundation
import PulseKit

/// Why a device cannot write (acknowledge or silence) on a server.
///
/// Codes as a single string, its `stableString`. These strings are stable on disk: never renamed, only added to.
/// Decoding a value that is not a string throws `DecodingError`; any string decodes (see `init(stableString:)`).
public enum WriteDenial: Hashable, Codable, Sendable {
  /// The server said no, with its own code (kept open so a newer server's code survives).
  case server(OpenEnum<DeviceWriteDenialCode>)
  /// The device holds no credential for this server.
  case credentialNotReceived
  /// The server is reached through an origin it does not accept writes from.
  case crossOrigin
  /// A proxy in front of the server refused the write.
  case proxyRefused
  /// The server does not support writes (no `writes` capability, or no hint yet).
  case unsupported
  /// The server is not this device's push server.
  case notPushServer
  /// A write was attempted and refused with this reason.
  case refused(MutationRefusalReason)

  /// The stable on-disk spelling: `server:<code>`, `refused:<reason>`, or one of `credential-not-received`,
  /// `cross-origin`, `proxy-refused`, `unsupported`, `not-push-server`.
  public var stableString: String {
    switch self {
    case .server(let code): "server:" + code.rawValue
    case .credentialNotReceived: "credential-not-received"
    case .crossOrigin: "cross-origin"
    case .proxyRefused: "proxy-refused"
    case .unsupported: "unsupported"
    case .notPushServer: "not-push-server"
    case .refused(let reason): "refused:" + reason.rawValue
    }
  }

  /// Parses a stable string. Total: an unknown `server:` code is kept as `.server(.unknown(code))`, an unknown
  /// `refused:` reason becomes `.refused(.internal)`, and any other string becomes `.server(.unknown(string))`
  /// (a record from a newer build; the raw text is kept for diagnostics).
  public init(stableString: String) {
    let serverPrefix = "server:"
    let refusedPrefix = "refused:"
    if stableString.hasPrefix(serverPrefix) {
      self = .server(OpenEnum(rawValue: String(stableString.dropFirst(serverPrefix.count))))
      return
    }
    if stableString.hasPrefix(refusedPrefix) {
      let raw = String(stableString.dropFirst(refusedPrefix.count))
      self = .refused(MutationRefusalReason(rawValue: raw) ?? .internal)
      return
    }
    switch stableString {
    case "credential-not-received": self = .credentialNotReceived
    case "cross-origin": self = .crossOrigin
    case "proxy-refused": self = .proxyRefused
    case "unsupported": self = .unsupported
    case "not-push-server": self = .notPushServer
    default: self = .server(.unknown(stableString))
    }
  }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    self.init(stableString: try container.decode(String.self))
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(stableString)
  }
}

/// What the server last told this device about its write permissions, and when.
public struct DeviceWriteHint: Hashable, Codable, Sendable {
  /// The device may acknowledge alerts.
  public var ack: Bool
  /// The device may silence alerts.
  public var silence: Bool
  /// Why a write is unavailable; nil when both are allowed.
  public var denial: WriteDenial?
  /// When the hint was received.
  public var at: Date

  public init(ack: Bool, silence: Bool, denial: WriteDenial?, at: Date) {
    self.ack = ack
    self.silence = silence
    self.denial = denial
    self.at = at
  }

  /// No writes, because nothing is known yet.
  public static func unknown(at: Date) -> DeviceWriteHint {
    DeviceWriteHint(ack: false, silence: false, denial: .unsupported, at: at)
  }
}

/// Whether this device can write on a server right now, decided by `WriteAvailability.decide`.
public struct WriteAvailability: Sendable, Equatable {
  /// Acknowledge is available.
  public var ack: Bool
  /// Silence is available.
  public var silence: Bool
  /// Why a write is unavailable; nil when both are available.
  public var reason: WriteDenial?

  public init(ack: Bool, silence: Bool, reason: WriteDenial?) {
    self.ack = ack
    self.silence = silence
    self.reason = reason
  }

  /// No writes; the server does not support them.
  public static let none = WriteAvailability(ack: false, silence: false, reason: .unsupported)
}
