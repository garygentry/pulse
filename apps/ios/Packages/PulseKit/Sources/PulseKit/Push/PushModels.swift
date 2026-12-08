import Foundation

// MARK: - Identifiers

/// The non-secret device id the server assigns at redemption: `dev_` + 11 base64url characters
/// (`DEVICE_ID_PATTERN`). It is shown in Diagnostics and matches the server's device list.
public struct DeviceID: Hashable, Codable, Sendable, CustomStringConvertible {
  /// The validated raw value.
  public let rawValue: String

  /// `nil` unless `raw` wholly matches `PushLimits.deviceIDPattern` (no trimming).
  public init?(validating raw: String) {
    guard PushLimits.isDeviceID(raw) else { return nil }
    self.rawValue = raw
  }

  /// Decodes one string and validates it. A mismatch throws `DecodingError.dataCorrupted` whose description names
  /// no value.
  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let raw = try container.decode(String.self)
    guard PushLimits.isDeviceID(raw) else {
      throw DecodingError.dataCorrupted(
        .init(codingPath: container.codingPath, debugDescription: "Device id does not match the device id pattern"))
    }
    self.rawValue = raw
  }

  /// Writes the raw string.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }

  public var description: String { rawValue }
}

// MARK: - Enumerations

/// `push-environment`. The APNs environment a device token belongs to: sandbox for Debug builds, production for
/// Release. No value fallback: an unknown value in a response means "needs refresh", and an unknown value is never
/// sent.
public enum PushEnvironment: String, CaseIterable, Sendable, Hashable, Codable {
  case sandbox, production
}

/// `push-severity`. Unknown wire value → `.unknown` (contract fallback).
public enum PushSeverity: String, ContractFallback, Codable {
  case critical, warning, info, unknown
  public static let contractFallback = PushSeverity.unknown
}

/// `push-alert-status`. Unknown wire value → `.firing` (contract fallback).
public enum PushAlertStatus: String, ContractFallback, Codable {
  case firing, resolved
  public static let contractFallback = PushAlertStatus.firing
}

/// `push-kind`. An unknown wire value is handled as an unknown kind; there is no value fallback.
public enum PushKind: String, CaseIterable, Sendable, Hashable, Codable {
  case alert, summary, test
}

/// `push-interruption-level`. Unknown wire value → `.active` (contract fallback). The system applies the level
/// itself; the app reads it only for diagnostics.
public enum PushInterruptionLevel: String, ContractFallback, Codable {
  case passive, active
  case timeSensitive = "time-sensitive"
  public static let contractFallback = PushInterruptionLevel.active
}

/// `push-category`. The raw values are the notification category identifiers the app registers. Unknown wire value
/// → no category.
public enum PushCategory: String, CaseIterable, Sendable, Hashable, Codable {
  case alertFiring = "PULSE_ALERT_FIRING"
  case alertResolved = "PULSE_ALERT_RESOLVED"
  case alertSummary = "PULSE_ALERT_SUMMARY"
  case test = "PULSE_TEST"
}

/// `push-target-screen`. Unknown wire value → `.home` (contract fallback).
public enum PushTargetScreen: String, ContractFallback, Codable {
  case alert, alerts, home
  public static let contractFallback: PushTargetScreen = .home
}

// MARK: - Preferences

/// Per-severity switches (`PushPreferences` on the wire). All three are required on the wire. The server applies
/// them, so a muted severity never reaches the phone. `unknown` severities filter as `warning` on the server.
public struct NotificationPreferences: Codable, Sendable, Equatable, Hashable {
  /// Deliver `critical` alerts.
  public var critical: Bool
  /// Deliver `warning` alerts and alerts with an unknown severity.
  public var warning: Bool
  /// Deliver `info` alerts.
  public var info: Bool

  public init(critical: Bool, warning: Bool, info: Bool) {
    self.critical = critical
    self.warning = warning
    self.info = info
  }

  /// All on. A new pairing starts here.
  public static let defaults = NotificationPreferences(critical: true, warning: true, info: true)
}

// MARK: - Request bodies

/// Request-side validation failures. Thrown before any I/O; never sent. No case carries input text.
public enum PushRequestValidationError: Error, Sendable, Equatable {
  /// The pairing token does not match `PAIR_TOKEN_PATTERN`.
  case tokenFormat
  /// The display name is empty after trimming, over 64 UTF-8 bytes, or outside `DISPLAY_NAME_PATTERN`.
  case displayName
  /// The APNs token hex does not match `APNS_TOKEN_PATTERN`.
  case apnsToken
  /// The encoded body is over `PushLimits.requestBodyBytes`.
  case bodyTooLarge(bytes: Int)
}

/// Body of `POST /api/push/pairings/redeem`. The type declares only its validating initialiser, so a request cannot
/// exist with an unchecked token or name.
public struct PairingRedeemRequest: Encodable, Sendable {
  /// The `pair` link parameter (`PAIR_TOKEN_PATTERN`). Never logged.
  public let token: String
  /// 1–64 UTF-8 bytes after trimming, matching `DISPLAY_NAME_PATTERN`.
  public let displayName: String

  enum CodingKeys: String, CodingKey { case token, displayName }

  /// Validates and normalises a redemption body.
  ///
  /// - `token` must wholly match `PushLimits.pairTokenPattern`. It is not trimmed: a link parameter with surrounding
  ///   space is not a valid token.
  /// - `displayName` is trimmed of `.whitespacesAndNewlines` and not Unicode-normalised. It must then be
  ///   1…`PushLimits.displayNameBytes` UTF-8 bytes, and every scalar must satisfy `PushLimits.isDisplayNameScalar`.
  ///   The trimmed value is what is stored and sent.
  /// - The encoded body must be at most `PushLimits.requestBodyBytes`.
  ///
  /// Neither input appears in the thrown error.
  /// - Throws: `.tokenFormat`, `.displayName` or `.bodyTooLarge(bytes:)`, checked in that order.
  public init(validatingToken token: String, displayName: String) throws(PushRequestValidationError) {
    guard PushLimits.isPairToken(token) else { throw .tokenFormat }
    let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    guard PushLimits.isValidDisplayName(name) else { throw .displayName }
    self.token = token
    self.displayName = name
    let bytes = PushRequestEncoding.size(of: self)
    guard bytes <= PushLimits.requestBodyBytes else { throw .bodyTooLarge(bytes: bytes) }
  }
}

/// Body of `PUT /api/push/device`. Every field is required; the request replaces all three on the server.
public struct DeviceRegistrationRequest: Encodable, Sendable {
  /// Lowercase hex, 64–200 characters (`APNS_TOKEN_PATTERN`). Never logged in full.
  public let apnsToken: String
  /// The build's environment. `PushEnvironment` has no unknown case, so an unknown value cannot be sent.
  public let environment: PushEnvironment
  /// The preferences the server should apply.
  public let preferences: NotificationPreferences

  enum CodingKeys: String, CodingKey { case apnsToken, environment, preferences }

  /// Builds the body from the token APNs delivered, rendered as lowercase hex (two digits per byte).
  /// - Throws: `.apnsToken` (for example an empty or over-100-byte token), or `.bodyTooLarge(bytes:)`.
  public init(apnsToken: Data, environment: PushEnvironment, preferences: NotificationPreferences)
    throws(PushRequestValidationError) {
    try self.init(validatingHex: PushRequestEncoding.lowercaseHex(apnsToken),
                  environment: environment, preferences: preferences)
  }

  /// The same validation from a hex string, lowercased first, as the server does.
  init(validatingHex hex: String, environment: PushEnvironment, preferences: NotificationPreferences)
    throws(PushRequestValidationError) {
    let lower = hex.lowercased()
    guard PushLimits.isAPNsToken(lower) else { throw .apnsToken }
    self.apnsToken = lower
    self.environment = environment
    self.preferences = preferences
    let bytes = PushRequestEncoding.size(of: self)
    guard bytes <= PushLimits.requestBodyBytes else { throw .bodyTooLarge(bytes: bytes) }
  }
}

/// The one encoder for push request bodies, so validation and sending measure the same bytes.
enum PushRequestEncoding {
  /// `.sortedKeys` (deterministic bytes) and `.withoutEscapingSlashes`. Keys equal property names.
  static func encoder() -> JSONEncoder {
    let e = JSONEncoder()
    e.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return e
  }

  /// The encoded body, or `nil` if the encoder throws (the caller treats that as an over-limit body).
  static func encode(_ value: some Encodable) -> Data? { try? encoder().encode(value) }

  /// Byte count of `encode(value)`, or `Int.max` when encoding failed.
  static func size(of value: some Encodable) -> Int { encode(value)?.count ?? Int.max }

  /// Lowercase hex of `data`, two digits per byte, with no Foundation formatting.
  static func lowercaseHex(_ data: Data) -> String {
    let digits = Array("0123456789abcdef".utf8)
    var out: [UInt8] = []
    out.reserveCapacity(data.count * 2)
    for byte in data {
      out.append(digits[Int(byte >> 4)])
      out.append(digits[Int(byte & 0x0F)])
    }
    return String(decoding: out, as: UTF8.self)
  }
}

// MARK: - Responses

/// 201 response to a redemption. `credential` appears in no other response. Never returned to callers.
public struct PairingRedeemResponse: Decodable, Sendable {
  /// Raw credential. Converted to `DeviceCredential` at once.
  let credential: String
  /// Raw device id.
  let deviceId: String
}

/// What a redemption returns: the validated credential and device id.
public struct PairingRedemption: Sendable {
  public let credential: DeviceCredential
  public let deviceID: DeviceID

  /// Validates a decoded 201 body. `nil` when either field fails its pattern. The raw credential string goes out of
  /// scope at the end of the call.
  init?(validating response: PairingRedeemResponse) {
    guard let credential = DeviceCredential(validating: response.credential),
          let deviceID = DeviceID(validating: response.deviceId) else { return nil }
    self.credential = credential
    self.deviceID = deviceID
  }
}

/// 200 response to a registration or refresh.
public struct DeviceRegistrationResponse: Decodable, Sendable {
  /// Raw id of the registered device; compared with the stored id by the caller.
  public let deviceId: String
  /// `.unknown` means the stored registration needs a refresh.
  public let environment: OpenEnum<PushEnvironment>
  /// The preferences the server now applies.
  public let preferences: NotificationPreferences
  /// ISO-8601 UTC; kept as a string.
  public let seenAt: WireTimestamp
}
