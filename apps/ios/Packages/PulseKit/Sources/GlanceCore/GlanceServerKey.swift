import Foundation

/// A saved server's identity, as GlanceCore sees it. The same UUID as ConnectionStore's `ServerID.raw`.
///
/// Codes as a single string (the uppercase UUID). Decoding a string that is not a UUID throws
/// `DecodingError.dataCorrupted`, so a damaged app-group file reads as no data.
public struct GlanceServerKey: Hashable, Codable, Sendable, CustomStringConvertible {
  public let raw: UUID

  public init(_ raw: UUID) {
    self.raw = raw
  }

  /// Parse an untrusted string (widget configuration, notice userInfo). Either case is accepted; nil when not a UUID.
  /// This is the only way an untrusted string becomes a key.
  public init?(validating string: String) {
    guard let raw = UUID(uuidString: string) else { return nil }
    self.raw = raw
  }

  /// The uppercase UUID string; also the file-name stem in the app group.
  public var description: String { raw.uuidString }

  public init(from decoder: any Decoder) throws {
    let container = try decoder.singleValueContainer()
    let string = try container.decode(String.self)
    guard let key = GlanceServerKey(validating: string) else {
      throw DecodingError.dataCorruptedError(in: container, debugDescription: "server key is not a UUID")
    }
    self = key
  }

  public func encode(to encoder: any Encoder) throws {
    var container = encoder.singleValueContainer()
    try container.encode(description)
  }
}
