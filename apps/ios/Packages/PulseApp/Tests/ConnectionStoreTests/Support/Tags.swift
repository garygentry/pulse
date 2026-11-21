import Testing

extension Tag {
  /// Touches the real Keychain (simulator only).
  @Tag static var keychain: Self
  /// Scans source text or build products.
  @Tag static var sourceScan: Self
}
