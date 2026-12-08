import Testing

extension Tag {
  /// Iterates `contract/index.json` or reads `contract/` files.
  @Tag static var fixtures: Self
  /// Uses a `MockServer` over real loopback sockets.
  @Tag static var loopback: Self
  /// Waits on real wall-clock time on purpose.
  @Tag static var realTime: Self
  /// Reads PulseMock source files and checks a rule over their text.
  @Tag static var sourceScan: Self
}
