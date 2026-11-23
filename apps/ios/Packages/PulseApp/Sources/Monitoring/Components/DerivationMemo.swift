/// Holds one derived value and the key it was computed from, so a screen recomputes a derivation only when its input
/// changes. Not observable: reading or filling it during `body` never invalidates a view.
@MainActor
final class DerivationMemo<Key: Equatable, Value> {
  private var stored: (key: Key, value: Value)?

  init() {}

  /// The stored value when `key` matches the stored key; otherwise computes, stores and returns a new one.
  func value(for key: Key, compute: () -> Value) -> Value {
    if let stored, stored.key == key { return stored.value }
    let value = compute()
    stored = (key, value)
    return value
  }
}
