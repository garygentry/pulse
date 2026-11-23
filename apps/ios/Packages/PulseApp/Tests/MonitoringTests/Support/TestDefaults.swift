import Foundation

/// A suite-named `UserDefaults` unique to one test, removed afterwards. Tests never touch the standard defaults.
struct TestDefaults {
  let suiteName: String
  let defaults: UserDefaults

  init() {
    suiteName = "pulse.monitoring.tests.\(UUID().uuidString)"
    guard let defaults = UserDefaults(suiteName: suiteName) else { fatalError("suite defaults") }
    self.defaults = defaults
  }

  /// Runs `body` with fresh defaults and removes the suite's domain afterwards.
  static func with<T>(_ body: (TestDefaults) throws -> T) rethrows -> T {
    let store = TestDefaults()
    defer { store.defaults.removePersistentDomain(forName: store.suiteName) }
    return try body(store)
  }
}
