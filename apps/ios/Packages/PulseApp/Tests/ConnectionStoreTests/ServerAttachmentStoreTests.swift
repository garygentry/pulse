import Foundation
import Security
import Testing
@testable import ConnectionStore

/// Namespaced per-server attachments: account naming, key validation, and per-server removal.
@Suite struct ServerAttachmentStoreTests {
  @Test("set, get and remove round-trip under the namespaced account name")
  func roundTrip() throws {
    let store = InMemorySecureStore()
    let attachments = ServerAttachmentStore(secureStore: store)
    let id = RecordFixtures.id(1)
    try attachments.set(Data("v1".utf8), for: "device", namespace: "push", server: id)
    #expect(store.snapshot().keys.sorted() == ["attachments/\(id)/push/device"])
    try attachments.set(Data("v2".utf8), for: "device", namespace: "push", server: id)
    #expect(try attachments.get("device", namespace: "push", server: id) == Data("v2".utf8))
    try attachments.remove("device", namespace: "push", server: id)
    #expect(try attachments.get("device", namespace: "push", server: id) == nil)
    try attachments.remove("device", namespace: "push", server: id)  // absent succeeds
  }

  @Test("invalid namespaces and keys are refused", arguments: [
    ("", "key"), ("ns", ""), ("a/b", "key"), ("ns", "k/ey"),
    (String(repeating: "n", count: 129), "key"), ("ns", String(repeating: "é", count: 65)),
  ])
  func invalidKeys(_ namespace: String, _ key: String) {
    let attachments = ServerAttachmentStore(secureStore: InMemorySecureStore())
    let id = RecordFixtures.id(1)
    #expect(throws: StoreError.invalidAttachmentKey) {
      try attachments.set(Data(), for: key, namespace: namespace, server: id)
    }
    #expect(throws: StoreError.invalidAttachmentKey) { try attachments.get(key, namespace: namespace, server: id) }
    #expect(throws: StoreError.invalidAttachmentKey) { try attachments.remove(key, namespace: namespace, server: id) }
  }

  @Test("a 128-byte component is accepted")
  func maxLength() throws {
    let name = String(repeating: "k", count: 128)
    #expect(try ServerAttachmentStore.account(key: name, namespace: name, server: RecordFixtures.id(1))
      == "attachments/\(RecordFixtures.id(1))/\(name)/\(name)")
  }

  @Test("removeAll deletes only that server's attachments and counts failures")
  func removeAll() throws {
    let store = InMemorySecureStore()
    let attachments = ServerAttachmentStore(secureStore: store)
    let a = RecordFixtures.id(1), b = RecordFixtures.id(2)
    try attachments.set(Data([1]), for: "k1", namespace: "push", server: a)
    try attachments.set(Data([2]), for: "k2", namespace: "glance", server: a)
    try attachments.set(Data([3]), for: "k1", namespace: "push", server: b)
    store.failNext(.delete, with: errSecIO)
    #expect(attachments.removeAll(for: a) == 1)
    #expect(attachments.removeAll(for: a) == 0)
    #expect(store.snapshot().keys.sorted() == ["attachments/\(b)/push/k1"])
  }

  @Test("removeAll counts an unreadable account list as one failure")
  func removeAllListFails() {
    let store = InMemorySecureStore()
    store.failNext(.accounts, with: errSecIO)
    #expect(ServerAttachmentStore(secureStore: store).removeAll(for: RecordFixtures.id(1)) == 1)
  }
}
