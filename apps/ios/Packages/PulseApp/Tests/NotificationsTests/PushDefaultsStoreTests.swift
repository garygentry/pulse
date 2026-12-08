import Foundation
import NotificationsCore
import Testing
@testable import Notifications

/// A fresh UserDefaults suite per test; `remove()` deletes it.
struct DefaultsSuite {
  let name = "test.\(UUID().uuidString)"
  var defaults: @Sendable () -> UserDefaults { { [name] in UserDefaults(suiteName: name)! } }
  func remove() { UserDefaults().removePersistentDomain(forName: name) }
}

@MainActor
@Suite("PushDefaultsStore", .timeLimit(.minutes(1)))
struct PushDefaultsStoreTests {
  @Test("An absent record is empty")
  func absentIsEmpty() {
    let suite = DefaultsSuite()
    defer { suite.remove() }
    #expect(PushDefaultsStore(defaults: suite.defaults).value == .empty)
    #expect(suite.defaults().data(forKey: PushDefaults.key) == nil)
  }

  @Test("Corrupt JSON is empty and logs defaults.decode")
  func corruptJSONIsEmptyWithFault() async throws {
    let suite = DefaultsSuite()
    defer { suite.remove() }
    let start = Date()
    suite.defaults().set(Data("{\"epochs\": 3".utf8), forKey: PushDefaults.key)
    #expect(PushDefaultsStore(defaults: suite.defaults).value == .empty)
    #expect(try await PushLogReader.contains("push.store.fault op=defaults.decode", since: start))
  }

  @Test("update writes through and a new store reads it back")
  func updateWritesThrough() {
    let suite = DefaultsSuite()
    defer { suite.remove() }
    let store = PushDefaultsStore(defaults: suite.defaults)
    let key = PushServerKey(raw: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!)
    let warning = PushWarning(id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
                              kind: .oldServerMaySend(nickname: "pulse-a"), at: Date(timeIntervalSince1970: 50))
    store.update {
      $0.epochs = [PushEpoch(server: key, since: Date(timeIntervalSince1970: 10))]
      $0.pendingWarnings = [warning]
      $0.pendingRemovedNotice = RemovedNotice(nickname: "pulse-a", at: Date(timeIntervalSince1970: 60))
      $0.lastBackgroundRunAt = Date(timeIntervalSince1970: 70)
    }
    #expect(store.value.pendingWarnings == [warning])
    #expect(suite.defaults().data(forKey: PushDefaults.key) != nil)
    #expect(PushDefaultsStore(defaults: suite.defaults).value == store.value)
  }

  @Test("The record encodes with sorted keys and seconds since 1970")
  func encodesSortedKeysAndSecondsSince1970() throws {
    let suite = DefaultsSuite()
    defer { suite.remove() }
    let store = PushDefaultsStore(defaults: suite.defaults)
    store.update {
      $0.lastAppliedBadgeReadAt = Date(timeIntervalSince1970: 1_000)
      $0.lastBackgroundRunAt = Date(timeIntervalSince1970: 2_000)
    }
    let data = try #require(suite.defaults().data(forKey: PushDefaults.key))
    let text = try #require(String(data: data, encoding: .utf8))
    #expect(text.contains("\"lastAppliedBadgeReadAt\":1000"))
    #expect(text.contains("\"lastBackgroundRunAt\":2000"))
    let keys = ["epochs", "lastAppliedBadgeReadAt", "lastBackgroundRunAt", "pendingWarnings"]
    let offsets = try keys.map { key in try #require(text.range(of: "\"\(key)\"")).lowerBound }
    #expect(offsets == offsets.sorted())
  }
}
