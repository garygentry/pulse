/// Randomness for reconnect jitter. Production uses `SystemRandomSource`;
/// tests inject `SeededRandomSource` so jitter is reproducible.
///
/// Concurrency: conforming types are value types or otherwise `Sendable`. An owner keeps one
/// in a `var` inside its isolation domain (for example `EventStream`'s actor state) and passes it `inout`.
public protocol RandomSource: RandomNumberGenerator, Sendable {}

/// The system's cryptographically secure generator. The default for every production owner.
public struct SystemRandomSource: RandomSource {
  /// Creates a system random source. It holds no state.
  public init() {}

  /// The next 64 random bits from `SystemRandomNumberGenerator`.
  public mutating func next() -> UInt64 {
    var generator = SystemRandomNumberGenerator()
    return generator.next()
  }
}

/// A deterministic SplitMix64 generator. For tests only; it is not cryptographically secure.
/// Two instances with the same seed produce the same sequence on every platform.
public struct SeededRandomSource: RandomSource, Equatable {
  private var state: UInt64

  /// Creates a generator whose sequence is fixed by `seed`.
  public init(seed: UInt64) { self.state = seed }

  /// The next value of the SplitMix64 sequence.
  public mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
