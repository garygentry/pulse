import Foundation
import Security
import Testing
@testable import ConnectionStore

private let thisDeviceOnly = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly as String

/// The exact Keychain queries and status handling, against a recording fake of the Security calls.
@Suite struct KeychainSecureStoreTests {
  private let fake = FakeKeychain()
  private var store: KeychainSecureStore { KeychainSecureStore(service: "pulse.tests.servers", api: fake.api) }

  /// The identity attributes every per-item query carries.
  private func expectIdentity(_ q: NSDictionary, account: String?, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(q[kSecClass as String] as? String == kSecClassGenericPassword as String, sourceLocation: sourceLocation)
    #expect(q[kSecAttrService as String] as? String == "pulse.tests.servers", sourceLocation: sourceLocation)
    #expect(q[kSecAttrAccount as String] as? String == account, sourceLocation: sourceLocation)
    #expect((q[kSecAttrSynchronizable as String] as? Bool) == false, sourceLocation: sourceLocation)
    #expect(q[kSecAttrAccessGroup as String] == nil, sourceLocation: sourceLocation)
  }

  @Test("a first write updates, then adds a ThisDeviceOnly, non-synchronisable item")
  func firstWriteAdds() throws {
    try store.write(Data("one".utf8), account: "a")
    #expect(fake.ops == [.update, .add])
    let add = fake.calls[1].query
    expectIdentity(add, account: "a")
    #expect(add[kSecValueData as String] as? Data == Data("one".utf8))
    #expect(add[kSecAttrAccessible as String] as? String == thisDeviceOnly)
    #expect(try store.read(account: "a") == Data("one".utf8))
  }

  @Test("writing an existing item updates it and rewrites its accessibility")
  func updateMigratesAccessibility() throws {
    fake.seed("a", Data("old".utf8), accessible: kSecAttrAccessibleWhenUnlocked as String)
    try store.write(Data("new".utf8), account: "a")
    #expect(fake.ops == [.update])
    let call = fake.calls[0]
    expectIdentity(call.query, account: "a")
    #expect(call.attributes?[kSecAttrAccessible as String] as? String == thisDeviceOnly)
    #expect(call.attributes?[kSecValueData as String] as? Data == Data("new".utf8))
    #expect(fake.accessible("a") == thisDeviceOnly)
  }

  @Test("an add that loses a race retries the update once")
  func duplicateRetriesUpdate() throws {
    fake.force(.update, errSecItemNotFound)
    fake.force(.add, errSecDuplicateItem)
    fake.seed("a", Data("theirs".utf8))
    try store.write(Data("mine".utf8), account: "a")
    #expect(fake.ops == [.update, .add, .update])
    #expect(try store.read(account: "a") == Data("mine".utf8))
  }

  @Test("write failures surface their status")
  func writeFailures() {
    fake.force(.update, errSecInteractionNotAllowed)
    #expect(throws: StoreError.keychain(errSecInteractionNotAllowed)) { try store.write(Data(), account: "a") }
    fake.force(.add, errSecIO)
    #expect(throws: StoreError.keychain(errSecIO)) { try store.write(Data(), account: "a") }
  }

  @Test("a read asks for one item's data; absent is nil")
  func readQuery() throws {
    #expect(try store.read(account: "missing") == nil)
    let q = fake.calls[0].query
    expectIdentity(q, account: "missing")
    #expect((q[kSecReturnData as String] as? Bool) == true)
    #expect(q[kSecMatchLimit as String] as? String == kSecMatchLimitOne as String)
  }

  @Test("a non-Data read result is errSecDecode; other statuses surface")
  func readFailures() {
    fake.seed("a", Data([1]))
    fake.returnNonData()
    #expect(throws: StoreError.keychain(errSecDecode)) { try store.read(account: "a") }
    fake.force(.copyMatching, errSecInteractionNotAllowed)
    #expect(throws: StoreError.keychain(errSecInteractionNotAllowed)) { try store.read(account: "a") }
  }

  @Test("delete succeeds for present and absent items; other statuses surface")
  func deleteQuery() throws {
    fake.seed("a", Data([1]))
    try store.delete(account: "a")
    try store.delete(account: "a")
    expectIdentity(fake.calls[0].query, account: "a")
    #expect(try store.read(account: "a") == nil)
    fake.force(.delete, errSecIO)
    #expect(throws: StoreError.keychain(errSecIO)) { try store.delete(account: "a") }
  }

  @Test("accounts(withPrefix:) lists the service without an account and filters")
  func accountsQuery() throws {
    #expect(try store.accounts(withPrefix: "attachments/").isEmpty)
    fake.seed("servers.v1", Data([1]))
    fake.seed("attachments/x/ns/k", Data([2]))
    #expect(try store.accounts(withPrefix: "attachments/") == ["attachments/x/ns/k"])
    let q = fake.calls[1].query
    expectIdentity(q, account: nil)
    #expect((q[kSecReturnAttributes as String] as? Bool) == true)
    #expect(q[kSecMatchLimit as String] as? String == kSecMatchLimitAll as String)
    fake.force(.copyMatching, errSecIO)
    #expect(throws: StoreError.keychain(errSecIO)) { try store.accounts(withPrefix: "") }
  }

  @Test("no query or attribute dictionary of any operation carries kSecAttrAccessGroup")
  func noAccessGroupInAnyQueryShape() throws {
    try store.write(Data("one".utf8), account: "a")
    try store.write(Data("two".utf8), account: "a")
    _ = try store.read(account: "a")
    _ = try store.accounts(withPrefix: "")
    try store.delete(account: "a")
    let calls = fake.calls
    #expect(Set(calls.map(\.op)) == [.copyMatching, .add, .update, .delete])
    for call in calls {
      #expect(call.query[kSecAttrAccessGroup as String] == nil)
      #expect(call.attributes?[kSecAttrAccessGroup as String] == nil)
    }
  }

  @Test("defaultService is the bundle id plus .servers")
  func defaultService() {
    #expect(KeychainSecureStore.defaultService.hasSuffix(".servers"))
    #expect(KeychainSecureStore().service == KeychainSecureStore.defaultService)
  }
}

/// Whether this process may use the Keychain. A test process without an application identifier
/// (the package test host) gets `errSecMissingEntitlement` for every call.
enum KeychainProbe {
  static let available: Bool = {
    let status = SecItemCopyMatching([
      kSecClass: kSecClassGenericPassword,
      kSecAttrService: "pulse.tests.probe.\(UUID().uuidString)",
      kSecMatchLimit: kSecMatchLimitOne,
    ] as CFDictionary, nil)
    return status != errSecMissingEntitlement
  }()
}

/// Real-Keychain round trips. Every test uses its own service and deletes it afterwards.
@Suite(.tags(.keychain), .enabled(if: KeychainProbe.available, "this test host has no Keychain entitlement"))
struct KeychainSecureStoreSystemTests {
  private func withStore(_ body: (KeychainSecureStore) throws -> Void) throws {
    let store = KeychainSecureStore(service: "pulse.tests.\(UUID().uuidString)")
    defer {
      SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: store.service] as CFDictionary)
    }
    try body(store)
  }

  @Test("write, read, update and delete round trip; absent reads and deletes succeed")
  func roundTrip() throws {
    try withStore { store throws in
      #expect(try store.read(account: "a") == nil)
      try store.delete(account: "a")
      try store.write(Data("one".utf8), account: "a")
      #expect(try store.read(account: "a") == Data("one".utf8))
      try store.write(Data("two".utf8), account: "a")
      #expect(try store.read(account: "a") == Data("two".utf8))
      try store.delete(account: "a")
      #expect(try store.read(account: "a") == nil)
    }
  }

  @Test("accounts(withPrefix:) filters by prefix")
  func accountsFilter() throws {
    try withStore { store throws in
      #expect(try store.accounts(withPrefix: "attachments/").isEmpty)
      try store.write(Data([1]), account: "servers.v1")
      try store.write(Data([2]), account: "attachments/x/ns/k1")
      #expect(try store.accounts(withPrefix: "attachments/") == ["attachments/x/ns/k1"])
    }
  }

  @Test("stored items are AfterFirstUnlockThisDeviceOnly and not synchronisable")
  func itemAttributes() throws {
    try withStore { store throws in
      try store.write(Data("v".utf8), account: "attrs")
      let query: [CFString: Any] = [
        kSecClass: kSecClassGenericPassword,
        kSecAttrService: store.service,
        kSecAttrAccount: "attrs",
        kSecAttrSynchronizable: kSecAttrSynchronizableAny,
        kSecReturnAttributes: true,
        kSecMatchLimit: kSecMatchLimitOne,
      ]
      var out: CFTypeRef?
      #expect(SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess)
      let attributes = try #require(out as? [CFString: Any])
      #expect(attributes[kSecAttrAccessible] as? String == thisDeviceOnly)
      #expect((attributes[kSecAttrSynchronizable] as? NSNumber)?.boolValue ?? false == false)
    }
  }
}
