import Foundation
import PulseKit
import Synchronization
@testable import ConnectionStore

/// A thread-safe append-only log for ordering assertions.
final class Recorder<Element: Sendable>: Sendable {
  private let items = Mutex<[Element]>([])
  func append(_ item: Element) { items.withLock { $0.append(item) } }
  var values: [Element] { items.withLock { $0 } }
}

/// A one-shot gate: `wait()` suspends until `open()` (or returns at once when already open).
final class Gate: Sendable {
  private let state = Mutex<(open: Bool, waiters: [CheckedContinuation<Void, Never>])>((false, []))

  func wait() async {
    await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
      let resumeNow = state.withLock { s -> Bool in
        if s.open { return true }
        s.waiters.append(cont)
        return false
      }
      if resumeNow { cont.resume() }
    }
  }

  func open() {
    let waiters = state.withLock { s -> [CheckedContinuation<Void, Never>] in
      s.open = true
      defer { s.waiters = [] }
      return s.waiters
    }
    for waiter in waiters { waiter.resume() }
  }
}

/// Polls `condition` with yields, bounded; returns whether it became true.
func settle(maxYields: Int = 10_000, _ condition: () -> Bool) async -> Bool {
  for _ in 0..<maxYields {
    if condition() { return true }
    await Task.yield()
  }
  return condition()
}

enum RegistryFixtures {
  static func url(_ n: Int) -> URL { URL(string: "https://pulse\(n).example.com")! }

  /// A loaded registry over `store`.
  static func registry(_ store: InMemorySecureStore = InMemorySecureStore()) async -> ServerRegistry {
    let registry = ServerRegistry(secureStore: store, attachments: ServerAttachmentStore(secureStore: store))
    _ = await registry.load()
    return registry
  }

  /// Adds `https://pulse<n>.example.com` and returns its id.
  static func add(_ n: Int, to registry: ServerRegistry, activate: Bool = true) async throws -> ServerID {
    let (outcome, _) = try await registry.add(baseURL: url(n), nickname: nil, handshake: nil, activate: activate)
    guard case .saved(let id) = outcome else { throw StoreError.unknownServer(RecordFixtures.id(0)) }
    return id
  }

  /// The record persisted in `store`.
  static func persisted(_ store: InMemorySecureStore) throws -> ServerListRecord? {
    guard let bytes = store.snapshot()[ServerListRecord.account] else { return nil }
    return try ServerListRecord.decode(bytes).get()
  }

  static func handshake(_ outcome: HandshakeRecord.Outcome = .compatible) -> HandshakeRecord {
    HandshakeRecord(outcome: .known(outcome), contract: nil, capabilities: [], at: Date(timeIntervalSince1970: 1_795_132_800))
  }
}
