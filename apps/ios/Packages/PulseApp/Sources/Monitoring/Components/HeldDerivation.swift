import Observation

/// Holds a derivation computed off the main actor from a key (a store value plus search or filter). A result is
/// assigned only when its task was not cancelled and its key still equals the current key, so a slow derivation for
/// an older key never overwrites a newer one.
@MainActor
@Observable
final class HeldDerivation<Key: Equatable & Sendable, Value: Sendable> {
  /// The last applied result.
  private(set) var value: Value?
  /// The key `value` was derived from.
  private(set) var key: Key?

  init() {}

  /// Derives `key` with `compute` and assigns the result only if `!Task.isCancelled` and `current() == key`.
  func derive(_ key: Key, current: () -> Key?, compute: @Sendable (Key) async -> Value) async {
    let result = await compute(key)
    guard Self.shouldApply(cancelled: Task.isCancelled, derivedFrom: key, current: current()) else { return }
    self.key = key
    value = result
  }

  /// The stale-result rule: apply only an uncancelled result whose key is still current.
  nonisolated static func shouldApply(cancelled: Bool, derivedFrom key: Key, current: Key?) -> Bool {
    !cancelled && current == key
  }
}
