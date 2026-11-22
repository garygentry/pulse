import Foundation
import PulseKit
import PulseTestSupport
import Security
import Testing
@testable import ConnectionStore

/// Registry mutations over `InMemorySecureStore`: add, duplicate, rename, switch, handshake records, failed writes,
/// load states and call-order serialisation.
@Suite(.timeLimit(.minutes(1))) struct ServerRegistryTests {
  typealias F = RegistryFixtures

  // MARK: Add

  @Test("adding to an empty list saves, activates and persists the server")
  func addFirst() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let (outcome, snapshot) = try await registry.add(
      baseURL: F.url(1), nickname: nil, handshake: nil, activate: true)
    guard case .saved(let id) = outcome else { Issue.record("expected .saved, got \(outcome)"); return }
    #expect(snapshot.servers.map(\.id) == [id])
    #expect(snapshot.servers.first?.nickname == "pulse1.example.com")
    #expect(snapshot.activeID == id)
    #expect(snapshot.recency == [id])
    #expect(snapshot.revision == 2)  // load is revision 1
    let persisted = try #require(try F.persisted(store))
    #expect(persisted == RecordFixtures.record(snapshot.servers, active: id, recency: [id]))
  }

  @Test("adding a saved address reports alreadySaved and writes nothing")
  func addDuplicate() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let first = try await F.add(1, to: registry)
    let before = store.snapshot()
    store.failNext(.write, with: errSecIO)  // would surface if add wrote
    let (outcome, snapshot) = try await registry.add(
      baseURL: F.url(1), nickname: "Other", handshake: nil, activate: true)
    #expect(outcome == .alreadySaved(first))
    #expect(snapshot.revision == 2)
    #expect(snapshot.servers.count == 1)
    #expect(store.snapshot() == before)
  }

  @Test("adding a second server activates it and puts it first in recency")
  func addSecond() async throws {
    let registry = await F.registry()
    let first = try await F.add(1, to: registry)
    let (outcome, snapshot) = try await registry.add(
      baseURL: F.url(2), nickname: nil, handshake: nil, activate: true)
    let second = try #require({ if case .saved(let id) = outcome { id } else { nil } }())
    #expect(snapshot.activeID == second)
    #expect(snapshot.recency == [second, first])
    #expect(snapshot.servers.map(\.id) == [first, second])
  }

  @Test("activate false appends to recency, except that the first server always becomes active")
  func addWithoutActivating() async throws {
    let registry = await F.registry()
    let first = try await F.add(1, to: registry, activate: false)
    let (_, snapshot) = try await registry.add(baseURL: F.url(2), nickname: nil, handshake: nil, activate: false)
    let second = try #require(snapshot.servers.last?.id)
    #expect(snapshot.activeID == first)
    #expect(snapshot.recency == [first, second])
  }

  @Test("the nickname is trimmed; empty or missing falls back to the host", arguments: [
    (nil as String?, "pulse1.example.com"),
    ("", "pulse1.example.com"),
    ("  \n ", "pulse1.example.com"),
    ("  Lab rack  ", "Lab rack"),
  ])
  func addNickname(_ given: String?, _ expected: String) async throws {
    let registry = await F.registry()
    let (_, snapshot) = try await registry.add(baseURL: F.url(1), nickname: given, handshake: nil, activate: true)
    #expect(snapshot.servers.first?.nickname == expected)
  }

  @Test("an add carries its probe handshake into the saved record")
  func addWithHandshake() async throws {
    let registry = await F.registry()
    let record = F.handshake(.serverStarting)
    let (_, snapshot) = try await registry.add(baseURL: F.url(1), nickname: nil, handshake: record, activate: true)
    #expect(snapshot.servers.first?.lastHandshake == record)
  }

  // MARK: Switch

  @Test("switching moves the server to the front of recency")
  func switchMovesToFront() async throws {
    let registry = await F.registry()
    let a = try await F.add(1, to: registry)
    let b = try await F.add(2, to: registry)
    let c = try await F.add(3, to: registry)
    let snapshot = try await registry.switchTo(a)
    #expect(snapshot.activeID == a)
    #expect(snapshot.recency == [a, c, b])
  }

  @Test("switching to the active server writes nothing")
  func switchToActive() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    store.failNext(.write, with: errSecIO)
    let snapshot = try await registry.switchTo(a)
    #expect(snapshot.revision == 2)
    #expect(snapshot.activeID == a)
  }

  @Test("switching to an unknown id throws unknownServer")
  func switchUnknown() async throws {
    let registry = await F.registry()
    _ = try await F.add(1, to: registry)
    let ghost = RecordFixtures.id(99)
    await #expect(throws: StoreError.unknownServer(ghost)) { try await registry.switchTo(ghost) }
  }

  // MARK: Rename

  @Test("rename trims, and an empty or whitespace name reverts to the host", arguments: [
    ("  Home lab ", "Home lab"),
    ("", "pulse1.example.com"),
    (" \t\n", "pulse1.example.com"),
  ])
  func rename(_ given: String, _ expected: String) async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await registry.add(baseURL: F.url(1), nickname: "Start", handshake: nil, activate: true).snapshot
    let id = try #require(a.servers.first?.id)
    let snapshot = try await registry.rename(id, to: given)
    #expect(snapshot.servers.first?.nickname == expected)
    #expect(try F.persisted(store)?.servers.first?.nickname == expected)
  }

  @Test("an unchanged name commits nothing")
  func renameUnchanged() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    store.failNext(.write, with: errSecIO)
    let snapshot = try await registry.rename(a, to: " pulse1.example.com ")
    #expect(snapshot.revision == 2)
  }

  @Test("renaming an unknown id throws unknownServer")
  func renameUnknown() async {
    let registry = await F.registry()
    let ghost = RecordFixtures.id(42)
    await #expect(throws: StoreError.unknownServer(ghost)) { try await registry.rename(ghost, to: "x") }
  }

  // MARK: Handshake records

  @Test("recording a handshake persists it for that server only")
  func recordHandshake() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    let b = try await F.add(2, to: registry)
    let record = F.handshake(.clientTooOld)
    let snapshot = try await registry.recordHandshake(record, for: a)
    #expect(snapshot.servers.first { $0.id == a }?.lastHandshake == record)
    #expect(snapshot.servers.first { $0.id == b }?.lastHandshake == nil)
    #expect(snapshot.activeID == b)
    #expect(try F.persisted(store)?.servers.first { $0.id == a }?.lastHandshake == record)
  }

  @Test("recording a handshake for a removed server throws unknownServer")
  func recordHandshakeUnknown() async {
    let registry = await F.registry()
    let ghost = RecordFixtures.id(7)
    await #expect(throws: StoreError.unknownServer(ghost)) {
      try await registry.recordHandshake(F.handshake(), for: ghost)
    }
  }

  // MARK: Failed writes

  @Test("a failed write leaves memory and revision unchanged")
  func failedWriteChangesNothing() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    let before = try await registry.switchTo(a)  // no-op: the current snapshot
    let bytes = store.snapshot()

    store.failNext(.write, with: errSecInteractionNotAllowed)
    await #expect(throws: StoreError.keychain(errSecInteractionNotAllowed)) {
      try await registry.add(baseURL: F.url(2), nickname: nil, handshake: nil, activate: true)
    }
    store.failNext(.write, with: errSecIO)
    await #expect(throws: StoreError.keychain(errSecIO)) { try await registry.rename(a, to: "New") }

    #expect(try await registry.switchTo(a) == before)
    #expect(store.snapshot() == bytes)
    // The next successful write gets the next revision.
    #expect(try await registry.rename(a, to: "New").revision == before.revision + 1)
  }

  // MARK: Load states

  @Test("a reload reads back what mutations persisted")
  func reloadRoundTrip() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    _ = try await F.add(1, to: registry)
    let b = try await F.add(2, to: registry)
    let last = try await registry.rename(b, to: "Bee")
    let fresh = ServerRegistry(secureStore: store, attachments: ServerAttachmentStore(secureStore: store))
    let loaded = await fresh.load()
    guard case .loaded(let snapshot) = loaded else { Issue.record("expected .loaded, got \(loaded)"); return }
    #expect(snapshot.servers == last.servers)
    #expect(snapshot.activeID == last.activeID)
    #expect(snapshot.recency == last.recency)
  }

  @Test("a corrupt record loads empty and the first add overwrites it")
  func corruptThenAdd() async throws {
    let store = InMemorySecureStore(items: [ServerListRecord.account: Data("{junk".utf8)])
    let registry = ServerRegistry(secureStore: store, attachments: ServerAttachmentStore(secureStore: store))
    let loaded = await registry.load()
    guard case .corrupt(let snapshot) = loaded else { Issue.record("expected .corrupt, got \(loaded)"); return }
    #expect(snapshot.servers.isEmpty && snapshot.activeID == nil)
    let a = try await F.add(1, to: registry)
    #expect(try F.persisted(store)?.servers.map(\.id) == [a])
  }

  @Test("an unreadable Keychain blocks writes until a later load succeeds")
  func unavailableBlocksWrites() async throws {
    let store = InMemorySecureStore()
    store.failNext(.read, with: errSecInteractionNotAllowed)
    let registry = ServerRegistry(secureStore: store, attachments: ServerAttachmentStore(secureStore: store))
    let loaded = await registry.load()
    guard case .unavailable(let error, let snapshot) = loaded else {
      Issue.record("expected .unavailable, got \(loaded)"); return
    }
    #expect(error == .keychain(errSecInteractionNotAllowed))
    #expect(snapshot.servers.isEmpty)
    await #expect(throws: StoreError.keychain(errSecInteractionNotAllowed)) {
      try await registry.add(baseURL: F.url(1), nickname: nil, handshake: nil, activate: true)
    }
    #expect(store.snapshot().isEmpty)

    guard case .loaded = await registry.load() else { Issue.record("reload should succeed"); return }
    _ = try await F.add(1, to: registry)
    #expect(try F.persisted(store)?.servers.count == 1)
  }

  @Test("revisions increase strictly across load and every committed mutation")
  func revisionsIncrease() async throws {
    let registry = ServerRegistry(
      secureStore: InMemorySecureStore(), attachments: ServerAttachmentStore(secureStore: InMemorySecureStore()))
    let r1 = await registry.load().snapshot.revision
    let (_, s2) = try await registry.add(baseURL: F.url(1), nickname: nil, handshake: nil, activate: true)
    let r3 = await registry.load().snapshot.revision
    #expect(r1 < s2.revision && s2.revision < r3)
  }

  // MARK: Ordering

  @MainActor
  @Test("add, rename, switch and remove issued without awaiting run in call order")
  func concurrentMutationsRunInCallOrder() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    let b = try await F.add(2, to: registry)
    let c = try await F.add(3, to: registry)
    let base = try await registry.switchTo(c).revision
    let clock = TestClock()

    // Issued back to back from the main actor; none is awaited before the next is issued.
    let tasks: [Task<UInt64, any Error>] = [
      Task { @MainActor in try await registry.rename(a, to: "A1").revision },
      Task { @MainActor in try await registry.switchTo(b).revision },
      Task { @MainActor in try await registry.rename(b, to: "B1").revision },
      Task { @MainActor in try await registry.remove(c, participants: [], clock: clock).snapshot.revision },
      Task { @MainActor in
        try await registry.add(baseURL: F.url(4), nickname: nil, handshake: nil, activate: false).snapshot.revision
      },
      Task { @MainActor in try await registry.switchTo(a).revision },
    ]
    var revisions: [UInt64] = []
    for task in tasks { revisions.append(try await task.value) }
    #expect(revisions == (1...6).map { base + UInt64($0) })

    let final = try #require(try F.persisted(store))
    #expect(final.servers.map(\.nickname) == ["A1", "B1", "pulse4.example.com"])
    #expect(final.activeID == a)
    #expect(final.recency.prefix(2) == [a, b])
  }

  // MARK: Debug reset

  @Test("debugResetAll clears the list and attachments, runs no participant, and works before load")
  func debugResetAll() async throws {
    let store = InMemorySecureStore()
    let registry = await F.registry(store)
    let a = try await F.add(1, to: registry)
    try ServerAttachmentStore(secureStore: store).set(Data([1]), for: "device", namespace: "push", server: a)
    store.failNext(.read, with: errSecIO)  // the next load is unavailable, so writes are blocked
    _ = await registry.load()

    let snapshot = try await registry.debugResetAll()
    #expect(snapshot.servers.isEmpty && snapshot.activeID == nil && snapshot.recency.isEmpty)
    #expect(store.snapshot().isEmpty)
    // The write block is cleared too.
    _ = try await F.add(2, to: registry)

    let fresh = ServerRegistry(secureStore: store, attachments: ServerAttachmentStore(secureStore: store))
    _ = try await fresh.debugResetAll()
    #expect(store.snapshot().isEmpty)
  }
}
