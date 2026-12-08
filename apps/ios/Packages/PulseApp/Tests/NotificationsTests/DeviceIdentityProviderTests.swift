@testable import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import Synchronization
import Testing
@testable import Notifications

@MainActor
@Suite("DeviceIdentityProvider", .timeLimit(.minutes(1)))
struct DeviceIdentityProviderTests {
  let pairingStore = PairingStore(attachments: ServerAttachmentStore(secureStore: InMemorySecureStore()))

  static func server(_ n: Int) -> SavedServer {
    SavedServer(id: ServerID(raw: UUID()), baseURL: URL(string: "https://pulse-\(n).example.com")!,
                nickname: "pulse-\(n)", lastHandshake: nil)
  }

  func identity(for server: SavedServer, status: NotificationStatus = .on) -> DeviceIdentity {
    makeIdentity(server: server, record: PairingFixtures.record(confirmed: true), status: status)!
  }

  @Test("credential(for:) is nil for a server that is not the push server, or with push off")
  func credentialNilForNonPushServer() throws {
    let a = Self.server(1), b = Self.server(2)
    try PairingFixtures.seedPairing(store: pairingStore, server: a.id)
    try PairingFixtures.seedPairing(store: pairingStore, server: b.id)
    let provider = DeviceIdentityProvider(pairingStore: pairingStore)
    #expect(provider.credential(for: a.id) == nil)
    provider.update(identity(for: a))
    #expect(provider.credential(for: a.id) != nil)
    #expect(provider.credential(for: b.id) == nil)
  }

  @Test("credential(for:) reads the Keychain on every call")
  func credentialReadsKeychainEveryCall() throws {
    let a = Self.server(1)
    try PairingFixtures.seedPairing(store: pairingStore, server: a.id)
    let provider = DeviceIdentityProvider(pairingStore: pairingStore)
    provider.update(identity(for: a))
    let first = try #require(provider.credential(for: a.id))
    #expect(first.revealForAuthorization() == PairingFixtures.credentialText)
    #expect(pairingStore.deleteAll(for: a.id) == 0)
    #expect(provider.credential(for: a.id) == nil)
  }

  @Test("Each caller gets its own stream; ending one leaves the others")
  func streamsAreIndependent() async throws {
    let provider = DeviceIdentityProvider(pairingStore: pairingStore)
    let first = provider.changes()
    let second = provider.changes()
    #expect(provider.streamCount == 2)
    let id = ServerID(raw: UUID())

    let firstTask = Task { var got: [DeviceIdentityChange] = []; for await c in first { got.append(c) }; return got }
    firstTask.cancel()
    _ = await firstTask.value
    #expect(await eventually { provider.streamCount == 1 })

    provider.publish(.enabled(id))
    var iterator = second.makeAsyncIterator()
    #expect(await iterator.next() == .enabled(id))
  }

  @Test("A slow consumer keeps the newest eight changes")
  func bufferKeepsNewestEight() async throws {
    var provider: DeviceIdentityProvider? = DeviceIdentityProvider(pairingStore: pairingStore)
    let stream = try #require(provider).changes()
    let ids = (0..<10).map { _ in ServerID(raw: UUID()) }
    for id in ids { provider?.publish(.enabled(id)) }
    provider = nil
    var got: [DeviceIdentityChange] = []
    for await change in stream { got.append(change) }
    #expect(got == ids.suffix(8).map { .enabled($0) })
  }

  @Test("Every stream finishes when the provider is deallocated")
  func streamsFinishOnDeinit() async throws {
    var provider: DeviceIdentityProvider? = DeviceIdentityProvider(pairingStore: pairingStore)
    let stream = try #require(provider).changes()
    let loop = Task { @MainActor in
      var count = 0
      for await _ in stream { count += 1 }
      return count
    }
    await Task.yield()
    provider = nil
    #expect(await loop.value == 0)
  }

  @Test("update(_:) ignores an equal identity")
  func updateIgnoresEqualIdentity() async throws {
    let a = Self.server(1)
    let provider = DeviceIdentityProvider(pairingStore: pairingStore)
    provider.update(identity(for: a))
    let changed = Mutex(false)
    withObservationTracking { _ = provider.identity } onChange: { changed.withLock { $0 = true } }
    provider.update(identity(for: a))
    #expect(!changed.withLock { $0 })
    provider.update(identity(for: a, status: .settingUp))
    #expect(changed.withLock { $0 })
    #expect(provider.identity?.status == .settingUp)
  }

  @Test("An invalid stored device id gives no identity and a store fault")
  func invalidDeviceIDGivesNilIdentity() async throws {
    let start = Date()
    var record = PairingFixtures.record(confirmed: true)
    record.deviceID = "not-a-device-id"
    #expect(makeIdentity(server: Self.server(1), record: record, status: .on) == nil)
    #expect(makeIdentity(server: nil, record: PairingFixtures.record(confirmed: true), status: .on) == nil)
    #expect(makeIdentity(server: Self.server(1), record: nil, status: .off) == nil)
    #expect(try await PushLogReader.contains("push.store.fault op=identity.deviceID", since: start))

    let server = Self.server(2)
    let valid = try #require(makeIdentity(server: server, record: PairingFixtures.record(confirmed: true),
                                          status: .on))
    #expect(valid.server == server.id)
    #expect(valid.deviceID == PairingFixtures.deviceID)
    #expect(valid.displayName == PairingFixtures.displayName)
    #expect(valid.environment == .sandbox)
    #expect(valid.lastRefreshAt == PairingFixtures.registeredAt)
  }

  @Test("Every IdentityChangeKind maps to the change with the same server ids")
  func mapsEveryIdentityChangeKind() {
    let a = PushServerKey(raw: UUID()), b = PushServerKey(raw: UUID())
    let rows: [(IdentityChangeKind, DeviceIdentityChange)] = [
      (.enabled(a), .enabled(ServerID(raw: a.raw))),
      (.moved(from: a, to: b), .moved(from: ServerID(raw: a.raw), to: ServerID(raw: b.raw))),
      (.moved(from: a, to: nil), .moved(from: ServerID(raw: a.raw), to: nil)),
      (.revoked(a), .revoked(ServerID(raw: a.raw))),
      (.turnedOff(a), .turnedOff(ServerID(raw: a.raw))),
      (.serverRemoved(b), .serverRemoved(ServerID(raw: b.raw))),
    ]
    for (kind, expected) in rows { #expect(DeviceIdentityChange(kind) == expected) }
  }
}
