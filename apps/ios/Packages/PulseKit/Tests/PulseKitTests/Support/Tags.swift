import Testing

extension Tag {
  /// Iterates `contract/index.json` or reads `contract/` files.
  @Tag static var fixtures: Self
  /// Uses a `MockServer` over real loopback sockets.
  @Tag static var loopback: Self
  /// Scans source text or build products.
  @Tag static var sourceScan: Self
  /// Touches the real Keychain (simulator only).
  @Tag static var keychain: Self
  /// Waits on real wall-clock time on purpose.
  @Tag static var realTime: Self
}
