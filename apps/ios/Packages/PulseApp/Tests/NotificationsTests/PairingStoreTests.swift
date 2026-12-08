import Foundation
import NotificationsCore
import PulseKit
import Synchronization
import Testing
@testable import ConnectionStore
@testable import Notifications

/// A `SecureStore` over `InMemorySecureStore` that records write order and fails writes to chosen account suffixes.
final class ScriptedSecureStore: SecureStore {
  let inner = InMemorySecureStore()
  private let state = Mutex<(writes: [String], failingSuffixes: Set<String>)>(([], []))

  var writes: [String] { state.withLock { $0.writes } }
  func failWrites(endingWith suffix: String) { state.withLock { _ = $0.failingSuffixes.insert(suffix) } }

  func read(account: String) throws(StoreError) -> Data? { try inner.read(account: account) }
  func write(_ data: Data, account: String) throws(StoreError) {
    let fail = state.withLock { s in
      s.writes.append(account)
      return s.failingSuffixes.contains { account.hasSuffix($0) }
    }
    if fail { throw .keychain(-25299) }
    try inner.write(data, account: account)
  }
  func delete(account: String) throws(StoreError) { try inner.delete(account: account) }
  func accounts(withPrefix prefix: String) throws(StoreError) -> [String] {
    try inner.accounts(withPrefix: prefix)
  }
}

@Suite("PairingStore", .timeLimit(.minutes(1)))
struct PairingStoreTests {
  let secure = InMemorySecureStore()
  var store: PairingStore { PairingStore(attachments: ServerAttachmentStore(secureStore: secure)) }

  static func server(_ n: Int) -> SavedServer {
    SavedServer(id: ServerID(raw: UUID()), baseURL: URL(string: "https://pulse-\(n).example.com")!, nickname: "pulse-\(n)",
                lastHandshake: nil)
  }

  func writeRaw(_ data: Data, key: String, server: ServerID) throws {
    try ServerAttachmentStore(secureStore: secure).set(data, for: key, namespace: PairingStore.namespace,
                                                       server: server)
  }

  func hasAttachment(_ key: String, server: ServerID) throws -> Bool {
    try ServerAttachmentStore(secureStore: secure).get(key, namespace: PairingStore.namespace, server: server) != nil
  }

  @Test("The credential is written before the record")
  func credentialWrittenBeforeRecord() throws {
    let scripted = ScriptedSecureStore()
    let store = PairingStore(attachments: ServerAttachmentStore(secureStore: scripted))
    let id = ServerID(raw: UUID())
    try PairingFixtures.seedPairing(store: store, server: id)
    #expect(scripted.writes.count == 2)
    #expect(scripted.writes.first?.hasSuffix("/push/credential") == true)
    #expect(scripted.writes.last?.hasSuffix("/push/pairing") == true)
  }

  @Test("A failed record write leaves no credential behind")
  func failedRecordWriteLeavesNoCredential() throws {
    let scripted = ScriptedSecureStore()
    scripted.failWrites(endingWith: "/push/pairing")
    let store = PairingStore(attachments: ServerAttachmentStore(secureStore: scripted))
    let id = ServerID(raw: UUID())
    #expect(throws: PairingStoreError.keychain(-25299)) {
      try PairingFixtures.seedPairing(store: store, server: id)
    }
    #expect(try store.credential(for: id) == nil)
    #expect(try store.record(for: id) == nil)
    #expect(scripted.inner.snapshot().isEmpty)
  }

  @Test("A record round-trips, and update replaces only the record")
  func roundTripsRecord() throws {
    let id = ServerID(raw: UUID())
    var record = try PairingFixtures.seedPairing(store: store, server: id)
    record.lastError = RegistrationErrorSummary(code: .apnsUnavailable, at: Date(timeIntervalSince1970: 1_800_000_100))
    record.preferences.info = false
    record.needsRefresh = true
    try store.update(record, for: id)
    #expect(try store.record(for: id) == record)
    #expect(try store.record(for: id)?.isPendingSync == true)
    #expect(try store.credential(for: id)?.revealForAuthorization() == PairingFixtures.credentialText)
    #expect(try store.record(for: ServerID(raw: UUID())) == nil)

    let fresh = PairingRecord.fresh(deviceID: PairingFixtures.deviceID, displayName: "iPhone", environment: .production)
    #expect(fresh.preferences == .defaults && fresh.confirmedPreferences == nil && fresh.isPendingSync)
    #expect(!fresh.capabilitySuspended && !fresh.needsRefresh && !fresh.lastRefreshFailed)
    #expect(fresh.registeredAt == nil && fresh.lastError == nil && fresh.confirmedApnsTokenHex == nil)
  }

  @Test("A record with unknown members still decodes")
  func unknownMembersIgnored() throws {
    let id = ServerID(raw: UUID())
    let record = PairingFixtures.record(confirmed: true)
    var object = try JSONSerialization.jsonObject(with: PushRecordCoding.encoder().encode(record)) as! [String: Any]
    object["futureMember"] = "x"
    try writeRaw(JSONSerialization.data(withJSONObject: object), key: PairingStore.pairingKey, server: id)
    #expect(try store.record(for: id) == record)
  }

  @Test("A corrupt record throws and logs pairing.decode")
  func corruptRecordThrowsAndLogs() async throws {
    let id = ServerID(raw: UUID())
    let start = Date()
    try writeRaw(Data("{not json".utf8), key: PairingStore.pairingKey, server: id)
    #expect(throws: PairingStoreError.corruptRecord) { try store.record(for: id) }
    #expect(try await PushLogReader.contains("push.store.fault op=pairing.decode", since: start))
  }

  @Test("Credential bytes failing the pattern throw invalidCredential")
  func invalidCredentialBytesThrow() throws {
    let id = ServerID(raw: UUID())
    for bytes in [Data("short".utf8), Data(String(repeating: "A", count: 44).utf8), Data([0xFF, 0xFE])] {
      try writeRaw(bytes, key: PairingStore.credentialKey, server: id)
      #expect(throws: PairingStoreError.invalidCredential) { try store.credential(for: id) }
    }
  }

  @Test("Every StoreError case maps")
  func mapsEveryStoreErrorCase() {
    #expect(PairingStoreError(.keychain(-25308)) == .keychain(-25308))
    #expect(PairingStoreError(.corruptRecord) == .corruptRecord)
    #expect(PairingStoreError(.unknownServer(ServerID(raw: UUID()))) == .corruptRecord)
    let hits = Mutex(0)
    let mapped = PairingStoreError.$programmerErrorHook.withValue({ hits.withLock { $0 += 1 } }) {
      PairingStoreError(.invalidAttachmentKey)
    }
    #expect(mapped == .invalidKey)
    #expect(hits.withLock { $0 } == 1)
  }

  @Test("locate finds the push server")
  func locateFindsPushServer() throws {
    let servers = [Self.server(1), Self.server(2), Self.server(3)]
    let record = try PairingFixtures.seedPairing(store: store, server: servers[1].id)
    let result = store.locate(in: servers)
    #expect(result.located?.server == servers[1])
    #expect(result.located?.record == record)
    #expect(result.orphans.isEmpty && result.unreadable.isEmpty && result.duplicatesRemoved == 0)
    #expect(store.locate(in: [servers[0], servers[2]]).located == nil)
  }

  @Test("Duplicates keep the newest registeredAt and delete the others")
  func locateDuplicatesKeepNewestAndDelete() async throws {
    let servers = [Self.server(1), Self.server(2), Self.server(3)]
    let start = Date()
    try PairingFixtures.seedPairing(store: store, server: servers[0].id, at: Date(timeIntervalSince1970: 1_000))
    try PairingFixtures.seedPairing(store: store, server: servers[1].id, at: Date(timeIntervalSince1970: 3_000))
    try PairingFixtures.seedPairing(store: store, server: servers[2].id, confirmed: false)  // nil = distantPast
    let result = store.locate(in: servers)
    #expect(result.located?.server == servers[1])
    #expect(result.duplicatesRemoved == 2)
    for id in [servers[0].id, servers[2].id] {
      #expect(try !hasAttachment(PairingStore.credentialKey, server: id))
      #expect(try !hasAttachment(PairingStore.pairingKey, server: id))
    }
    #expect(try hasAttachment(PairingStore.credentialKey, server: servers[1].id))
    #expect(try await PushLogReader.contains("push.locate.duplicate count=2", since: start))
  }

  @Test("A registeredAt tie keeps the earlier server")
  func locateTieKeepsEarlierServer() throws {
    let servers = [Self.server(1), Self.server(2)]
    try PairingFixtures.seedPairing(store: store, server: servers[1].id)
    try PairingFixtures.seedPairing(store: store, server: servers[0].id)
    let result = store.locate(in: servers)
    #expect(result.located?.server == servers[0])
    #expect(result.duplicatesRemoved == 1)
    #expect(try !hasAttachment(PairingStore.credentialKey, server: servers[1].id))
  }

  @Test("A credential without a readable record is an orphan")
  func locateOrphanWithoutRecord() throws {
    let servers = [Self.server(1), Self.server(2), Self.server(3)]
    try writeRaw(Data(PairingFixtures.credentialText.utf8), key: PairingStore.credentialKey, server: servers[0].id)
    try writeRaw(Data(PairingFixtures.credentialText.utf8), key: PairingStore.credentialKey, server: servers[1].id)
    try writeRaw(Data("{".utf8), key: PairingStore.pairingKey, server: servers[1].id)
    try writeRaw(Data("bad".utf8), key: PairingStore.credentialKey, server: servers[2].id)
    let result = store.locate(in: servers)
    #expect(result.located == nil)
    #expect(result.orphans == servers.map(\.id))
    #expect(result.unreadable.isEmpty)
    // locate makes no deletions for orphans; start() undoes them.
    #expect(try hasAttachment(PairingStore.credentialKey, server: servers[0].id))
  }

  @Test("A Keychain error reading the credential marks the server unreadable")
  func locateUnreadableOnKeychainError() throws {
    let servers = [Self.server(1), Self.server(2)]
    try PairingFixtures.seedPairing(store: store, server: servers[0].id)
    secure.failNext(.read, with: -25308)
    let result = store.locate(in: servers)
    #expect(result.unreadable == [servers[0].id])
    #expect(result.located == nil)
    #expect(result.orphans.isEmpty)
    #expect(store.locate(in: servers).located?.server == servers[0])
  }

  @Test("The credential is read from the store on every call")
  func credentialReadEveryCall() throws {
    let id = ServerID(raw: UUID())
    try PairingFixtures.seedPairing(store: store, server: id)
    #expect(try store.credential(for: id) != nil)
    secure.failNext(.read, with: -25308)
    #expect(throws: PairingStoreError.keychain(-25308)) { try store.credential(for: id) }
    try ServerAttachmentStore(secureStore: secure).remove(PairingStore.credentialKey,
                                                          namespace: PairingStore.namespace, server: id)
    #expect(try store.credential(for: id) == nil)
  }

  @Test("deleteAll continues past a failure and counts it")
  func deleteAllContinuesPastFailure() throws {
    let id = ServerID(raw: UUID())
    try PairingFixtures.seedPairing(store: store, server: id)
    secure.failNext(.delete, with: -25308)
    #expect(store.deleteAll(for: id) == 1)
    #expect(try hasAttachment(PairingStore.credentialKey, server: id))
    #expect(try !hasAttachment(PairingStore.pairingKey, server: id))
    #expect(store.deleteAll(for: id) == 0)
    #expect(secure.snapshot().isEmpty)
  }
}
