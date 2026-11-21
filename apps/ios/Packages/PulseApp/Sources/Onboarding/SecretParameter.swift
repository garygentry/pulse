/// A claimed connect-link parameter value, such as a pairing token. Held in memory only.
///
/// Not printable, not reflectable, not codable, not comparable: every rendering Swift offers shows `<redacted>`, and
/// the raw value is read only through the one explicit reveal method below, so every read is greppable.
public struct SecretParameter: Sendable, CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
  /// The only stored property. `private`, so no other code path reads it.
  private let value: String

  /// Internal; only `LinkParameterBroker` creates values.
  init(_ value: String) { self.value = value }

  /// The raw value. Every read is greppable by this name.
  public func revealForRedemption() -> String { value }

  /// Always `"<redacted>"`.
  public var description: String { "<redacted>" }

  /// Always `"<redacted>"`.
  public var debugDescription: String { "<redacted>" }

  /// A mirror with no children, so `dump` and `String(reflecting:)` show nothing.
  public var customMirror: Mirror { Mirror(self, children: [:]) }
}
