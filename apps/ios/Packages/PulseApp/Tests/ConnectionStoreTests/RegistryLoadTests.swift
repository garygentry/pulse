import Foundation
import PulseKit
import Security
import Testing
@testable import ConnectionStore

/// Launch-time load of `servers.v1`: empty, repaired, corrupt and unavailable reads, and the orphan sweep.
@Suite struct RegistryLoadTests {
  private func stored(_ record: ServerListRecord) throws -> InMemorySecureStore {
    InMemorySecureStore(items: [ServerListRecord.account: try record.encoded()])
  }

  @Test("no item loads an empty list")
  func noItem() {
    let store = InMemorySecureStore()
    let result = ServerListRecord.load(from: store)
    #expect(result == .loaded(.empty, repairs: []))
    #expect(result.record == .empty)
    #expect(store.snapshot().isEmpty)
  }

  @Test("a valid record loads unchanged and is not rewritten")
  func validRecord() throws {
    let a = RecordFixtures.server(1), b = RecordFixtures.server(2)
    let record = RecordFixtures.record([a, b], active: b.id, recency: [b.id, a.id])
    let store = try stored(record)
    store.failNext(.write, with: errSecIO)  // would surface if load wrote
    #expect(ServerListRecord.load(from: store) == .loaded(record, repairs: []))
    // The queued write failure is still pending, so load wrote nothing.
    #expect(throws: StoreError.keychain(errSecIO)) { try store.write(Data(), account: "probe") }
  }

  @Test("a record needing repair is repaired and written back")
  func repairedWriteBack() throws {
    let a = RecordFixtures.server(1), b = RecordFixtures.server(2)
    let store = try stored(RecordFixtures.record([a, b], active: nil, recency: [b.id]))
    let result = ServerListRecord.load(from: store)
    let expected = RecordFixtures.record([a, b], active: b.id, recency: [b.id, a.id])
    #expect(result == .loaded(expected, repairs: [.appendedMissingRecency, .activatedMostRecent]))
    let written = try #require(store.snapshot()[ServerListRecord.account])
    #expect(try ServerListRecord.decode(written).get() == expected)
  }

  @Test("a failed repair write-back is not fatal")
  func repairWriteFails() throws {
    let a = RecordFixtures.server(1)
    let original = RecordFixtures.record([a], active: nil, recency: [])
    let store = try stored(original)
    store.failNext(.write, with: errSecIO)
    let result = ServerListRecord.load(from: store)
    #expect(result.record == RecordFixtures.record([a], active: a.id, recency: [a.id]))
    #expect(store.snapshot()[ServerListRecord.account] == (try original.encoded()))
  }

  @Test("a corrupt record starts empty and leaves the item in place", arguments: [
    ("garbage", Data("{not json".utf8), nil as Int?),
    ("newer format", Data(#"{"formatVersion":2,"servers":[],"recency":[]}"#.utf8), 2 as Int?),
    ("wrong shape", Data(#"{"formatVersion":1,"servers":"x","recency":[]}"#.utf8), 1 as Int?),
  ])
  func corrupt(_ label: String, _ bytes: Data, _ version: Int?) {
    let store = InMemorySecureStore(items: [
      ServerListRecord.account: bytes,
      "attachments/\(RecordFixtures.id(5))/push/device": Data([1]),
    ])
    let result = ServerListRecord.load(from: store)
    #expect(result == .corrupt(formatVersion: version), "\(label)")
    #expect(result.record == .empty)
    // Nothing is overwritten or swept until a successful mutation replaces the record.
    #expect(store.snapshot()[ServerListRecord.account] == bytes)
    #expect(store.snapshot().count == 2)
  }

  @Test("after a corrupt load, the first write replaces the corrupt item")
  func corruptThenWrite() throws {
    let store = InMemorySecureStore(items: [ServerListRecord.account: Data("junk".utf8)])
    #expect(ServerListRecord.load(from: store).record == .empty)
    let a = RecordFixtures.server(1)
    let next = RecordFixtures.record([a], active: a.id, recency: [a.id])
    try store.write(try next.encoded(), account: ServerListRecord.account)
    #expect(ServerListRecord.load(from: store) == .loaded(next, repairs: []))
  }

  @Test("a Keychain read failure is unavailable; a later load succeeds")
  func unavailable() throws {
    let a = RecordFixtures.server(1)
    let record = RecordFixtures.record([a], active: a.id, recency: [a.id])
    let store = try stored(record)
    store.failNext(.read, with: errSecInteractionNotAllowed)
    let result = ServerListRecord.load(from: store)
    #expect(result == .unavailable(.keychain(errSecInteractionNotAllowed)))
    #expect(result.record == .empty)
    #expect(store.snapshot()[ServerListRecord.account] == (try record.encoded()))
    #expect(ServerListRecord.load(from: store) == .loaded(record, repairs: []))
  }

  @Test("orphaned attachments are deleted at load; saved servers keep theirs")
  func orphanSweep() throws {
    let a = RecordFixtures.server(1)
    let store = try stored(RecordFixtures.record([a], active: a.id, recency: [a.id]))
    try store.write(Data([1]), account: "attachments/\(a.id)/push/device")
    try store.write(Data([2]), account: "attachments/\(RecordFixtures.id(2))/push/device")
    try store.write(Data([3]), account: "attachments/not-an-id/x/y")
    _ = ServerListRecord.load(from: store)
    #expect(Set(store.snapshot().keys) == [ServerListRecord.account, "attachments/\(a.id)/push/device"])
  }

  @Test("an empty list sweeps every attachment")
  func orphanSweepEmpty() throws {
    let store = InMemorySecureStore(items: ["attachments/\(RecordFixtures.id(3))/ns/k": Data([1])])
    #expect(ServerListRecord.load(from: store) == .loaded(.empty, repairs: []))
    #expect(store.snapshot().isEmpty)
  }

  @Test("sweep failures are counted and ignored")
  func sweepFailures() throws {
    let store = InMemorySecureStore(items: [
      "attachments/\(RecordFixtures.id(3))/ns/k": Data([1]),
      "attachments/\(RecordFixtures.id(4))/ns/k": Data([1]),
    ])
    store.failNext(.delete, with: errSecIO)
    #expect(ServerListRecord.sweepOrphanedAttachments(in: store, keeping: []) == 1)
    #expect(store.snapshot().count == 1)
    store.failNext(.accounts, with: errSecIO)
    #expect(ServerListRecord.sweepOrphanedAttachments(in: store, keeping: []) == 1)
    #expect(ServerListRecord.load(from: store) == .loaded(.empty, repairs: []))
  }
}
