import Foundation
import ConnectionStore
import PulseTestSupport

/// Builds started in-memory stores. Servers point at loopback ports nothing listens on, so a switch never reaches
/// a real host; the tests assert mutations and model state, never connection outcomes.
@MainActor
enum SettingsFixtures {
  static let first = URL(string: "https://127.0.0.1:9")!
  static let second = URL(string: "https://127.0.0.1:19")!

  static func store(_ servers: [(baseURL: URL, nickname: String?)] = [
    (baseURL: first, nickname: "Home"), (baseURL: second, nickname: "Lab"),
  ]) async -> ConnectionStore {
    let store = ConnectionStore.inMemory(servers: servers, clock: TestClock())
    await store.start()
    return store
  }

  static func server(_ store: ConnectionStore, _ nickname: String) -> SavedServer {
    store.servers.first { $0.nickname == nickname }!
  }

  /// A server that was never saved: every store mutation on it fails with `.unknownServer`.
  static func stranger() -> SavedServer {
    SavedServer(id: ServerID.make(), baseURL: URL(string: "https://127.0.0.1:29")!, nickname: "Gone",
                lastHandshake: nil)
  }
}
