import Foundation

/// One idempotency key per operator action, reused for every retry of that action. Not a secret, but never
/// logged. `Codable` as its raw string, so a failure notice can carry it.
public struct IdempotencyKey: Sendable, Hashable, Codable, CustomStringConvertible {
  /// The header value; always matches `MutationLimits.idempotencyKeyPattern`.
  public let rawValue: String

  /// 32 base64url characters from 24 bytes of `SystemRandomNumberGenerator` (a CSPRNG on Apple platforms).
  public static func make() -> IdempotencyKey {
    var generator = SystemRandomNumberGenerator()
    return make(using: &generator)
  }

  /// Deterministic variant for tests (`SeededRandomSource`). Production code calls `make()`.
  static func make(using generator: inout some RandomNumberGenerator) -> IdempotencyKey {
    var bytes = [UInt8]()
    bytes.reserveCapacity(24)
    for _ in 0..<3 { withUnsafeBytes(of: generator.next() as UInt64) { bytes.append(contentsOf: $0) } }
    let text = Data(bytes).base64EncodedString()  // 24 bytes → 32 chars, no padding
      .replacingOccurrences(of: "+", with: "-")
      .replacingOccurrences(of: "/", with: "_")
    return IdempotencyKey(unchecked: text)
  }

  /// Validates an untrusted value (a notice's userInfo, a decoded file). Nil unless it wholly matches
  /// `MutationLimits.idempotencyKeyPattern`.
  public init?(validating raw: String) {
    guard MutationLimits.isIdempotencyKey(raw) else { return nil }
    rawValue = raw
  }

  private init(unchecked raw: String) { rawValue = raw }

  /// `"<idempotency-key>"`: the value never reaches a log line through string interpolation.
  public var description: String { "<idempotency-key>" }

  /// Decodes a string and validates it; a non-matching string throws `DecodingError.dataCorrupted`.
  public init(from decoder: any Decoder) throws {
    let raw = try decoder.singleValueContainer().decode(String.self)
    guard let key = IdempotencyKey(validating: raw) else {
      throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "idempotency key"))
    }
    self = key
  }

  /// Encodes `rawValue`.
  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(rawValue)
  }
}
