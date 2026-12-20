import Foundation

// MARK: - OpenEnum

/// An enumerated wire field that never fails decoding.
///
/// Known values decode to `.known`; any other string decodes to `.unknown(raw)` and keeps the raw value, so it can
/// be shown as text or logged. `resolved(fallback:)` applies the contract's documented fallback for the field's
/// group (CONTRACT.md "Enum fallbacks"). Encoding writes the raw value back, so a round-trip is lossless.
public enum OpenEnum<Known>: Codable, Sendable, Hashable
where Known: RawRepresentable & CaseIterable & Sendable & Hashable, Known.RawValue == String {
  /// A value this build knows.
  case known(Known)
  /// A value added by a newer contract minor, or one outside the contract. Holds the raw string.
  case unknown(String)

  /// Creates from a raw wire string.
  public init(rawValue: String) {
    self = Known(rawValue: rawValue).map(OpenEnum.known) ?? .unknown(rawValue)
  }

  /// The raw wire string.
  public var rawValue: String {
    switch self {
    case .known(let k): k.rawValue
    case .unknown(let s): s
    }
  }

  /// The known value, or `nil` when unknown.
  public var known: Known? { if case .known(let k) = self { k } else { nil } }

  /// The known value, or `fallback` when unknown. Callers pass the value from the field's fallback group;
  /// each `Known` type documents its group's fallback as a `static let contractFallback` where one exists.
  public func resolved(fallback: Known) -> Known { known ?? fallback }

  /// Decodes a single JSON string. A string outside the known set becomes `.unknown`; a non-string throws.
  public init(from decoder: any Decoder) throws {
    self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
  }

  /// Encodes the raw wire string.
  public func encode(to encoder: any Encoder) throws {
    var c = encoder.singleValueContainer()
    try c.encode(rawValue)
  }
}

/// A known enum whose contract fallback is a member of the enum ("treat as `x`" rows).
public protocol ContractFallback: RawRepresentable & CaseIterable & Sendable & Hashable where RawValue == String {
  /// The value an unknown member is treated as, per CONTRACT.md "Enum fallbacks".
  static var contractFallback: Self { get }
}

extension OpenEnum where Known: ContractFallback {
  /// `resolved(fallback: Known.contractFallback)`.
  public var resolved: Known { resolved(fallback: Known.contractFallback) }
}

// MARK: - JSONScalar

/// A JSON value that may be a boolean, a number, a string or null (CONTRACT.md `boolean | number | string`).
public enum JSONScalar: Codable, Sendable, Hashable {
  /// A JSON `true` or `false`.
  case bool(Bool)
  /// A JSON number, integral or fractional.
  case number(Double)
  /// A JSON string.
  case string(String)
  /// A JSON `null`.
  case null

  /// Decodes in the order null, bool, number, string. Any other JSON type throws `DecodingError.typeMismatch`.
  public init(from decoder: any Decoder) throws {
    let c = try decoder.singleValueContainer()
    if c.decodeNil() {
      self = .null
    } else if let b = try? c.decode(Bool.self) {
      self = .bool(b)
    } else if let n = try? c.decode(Double.self) {
      self = .number(n)
    } else if let s = try? c.decode(String.self) {
      self = .string(s)
    } else {
      throw DecodingError.typeMismatch(
        JSONScalar.self,
        .init(codingPath: c.codingPath, debugDescription: "Expected a boolean, number, string or null"))
    }
  }

  /// Encodes the scalar as its JSON form.
  public func encode(to encoder: any Encoder) throws {
    var c = encoder.singleValueContainer()
    switch self {
    case .bool(let b): try c.encode(b)
    case .number(let n): try c.encode(n)
    case .string(let s): try c.encode(s)
    case .null: try c.encodeNil()
    }
  }
}

// MARK: - Timestamps

/// A wire timestamp, kept as the server's string.
public typealias WireTimestamp = String

extension WireTimestamp {
  /// Formats `date` as ISO-8601 UTC with exactly three fractional digits, truncated (never rounded) to the whole
  /// millisecond, e.g. `"2026-01-01T00:00:00.123Z"`. What a client sends for request timestamps such as `endsAt`.
  public init(_ date: Date) {
    let millis = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    let (seconds, fraction) = millis.quotientAndRemainder(dividingBy: 1000)
    let wholeSeconds = fraction < 0 ? seconds - 1 : seconds
    let ms = fraction < 0 ? fraction + 1000 : fraction
    let base = Date(timeIntervalSince1970: TimeInterval(wholeSeconds)).formatted(Date.ISO8601FormatStyle())
    let digits = String(ms)
    self = String(base.dropLast()) + "." + String(repeating: "0", count: 3 - digits.count) + digits + "Z"
  }

  /// Parses ISO-8601 with or without fractional seconds. `nil` when the format is not recognised.
  /// Used for display only; decoding never depends on it.
  public var date: Date? {
    if let d = try? Date(self, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)) { return d }
    return try? Date(self, strategy: Date.ISO8601FormatStyle())
  }
}
