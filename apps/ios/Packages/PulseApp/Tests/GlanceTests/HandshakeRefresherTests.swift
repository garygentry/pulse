@testable import ConnectionStore
import Foundation
import GlanceCore
import PulseKit
import PulseMock
import PulseTestSupport
import Synchronization
import Testing
@testable import Glance
@testable import Notifications

/// Two push-capable PulseMocks on loopback: "Home" (the active server) and "Lab". Both have a saved pairing whose
/// credential is the public placeholder, so `DeviceIdentityProvider.credential(for:)` answers for whichever is the
/// push server. The refresher's request goes through `HandshakeRefresher.liveFetch`, behind an optional gate.
@MainActor
final class RefresherHarness {
  nonisolated static let credentialText = String(repeating: "A", count: 43)
  nonisolated static let t0 = Date(timeIntervalSince1970: 1_767_225_600)

  let homeMock: MockServer
  let labMock: MockServer
  let store: ConnectionStore
  let identity: DeviceIdentityProvider
  let bridge: HandshakeCredentialBridge
  let clock = WallClock(RefresherHarness.t0)
  let fetch: RecordingFetch
  let refresher: HandshakeRefresher
  let homeServer: ServerID
  let lab: ServerID

  init(gated: Bool = false, pairings: Bool = true, canned: Result<SessionPayload, PulseError>? = nil) async throws {
    homeMock = try await MockServer.start(configuration: .init(pushCapability: true, writes: .available))
    labMock = try await MockServer.start(configuration: .init(pushCapability: true, writes: .available))
    let allowance = DebugTransportAllowance(loopbackEndpoints: Set([homeMock, labMock].map {
      DebugTransportAllowance.LoopbackEndpoint(host: "127.0.0.1", port: Int($0.port))
    }))
    let secure = InMemorySecureStore.seeded(servers: [(homeMock.baseURL, "Home"), (labMock.baseURL, "Lab")])
    store = ConnectionStore(dependencies: ConnectionStore.Dependencies(
      secureStore: secure, clock: ContinuousClock(), wallClock: { Date() },
      makeConnection: { PulseServerConnection(server: $0, transport: .debug(allowance)) },
      transport: .debug(allowance), makeReconnectPolicy: { ReconnectPolicy() },
      makeRandomSource: { SystemRandomSource() }, pathObserver: nil))
    await store.start()
    homeServer = store.servers.first { $0.nickname == "Home" }!.id
    lab = store.servers.first { $0.nickname == "Lab" }!.id

    let pairingStore = PairingStore(attachments: ServerAttachmentStore(secureStore: InMemorySecureStore()))
    if pairings {
      let credential = DeviceCredential(validating: Self.credentialText)!
      for id in [homeServer, lab] {
        try pairingStore.saveNewPairing(
          credential: credential,
          record: .fresh(deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone",
                         environment: .sandbox),
          for: id)
      }
    }
    identity = DeviceIdentityProvider(pairingStore: pairingStore)
    bridge = HandshakeCredentialBridge(identity: identity)
    fetch = RecordingFetch(live: HandshakeRefresher.liveFetch(store: store), gated: gated, canned: canned)
    let fetch = fetch
    let clock = clock
    refresher = HandshakeRefresher(store: store, identity: identity, credentials: bridge,
                                   wallClock: { clock.now },
                                   fetch: { server, credential in await fetch.call(server, credential) })
    // The store's own activation handshake (no credential) lands first, so it never races a one-shot record.
    try await waitFor { self.store.server(self.homeServer)?.lastHandshake != nil }
  }

  func makePushServer(_ server: ServerID?) {
    identity.update(server.map {
      DeviceIdentity(server: $0, deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone",
                     status: .on, environment: .sandbox, lastRefreshAt: nil)
    })
  }

  /// Polls `condition` every 10 ms for up to 5 s.
  func waitFor(_ condition: @MainActor () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
    try #require(condition())
  }

  /// Lets queued main-actor work run.
  func settle() async {
    for _ in 0..<200 { await Task.yield() }
  }

  /// Waits until no one-shot is in flight for `server`.
  func drain(_ server: ServerID) async throws {
    try await waitFor { !self.refresher.isInFlight(server) }
    await settle()
  }

  /// The session requests `mock` saw that carried `X-Pulse-Device`.
  func credentialledSessions(_ mock: MockServer) async throws -> [MockRequestRecord] {
    try await mock.recordedRequests().filter { $0.target.hasPrefix("/api/session") && $0.deviceHeader.count > 0 }
  }

  func stop() async {
    await homeMock.stop()
    await labMock.stop()
  }
}

/// Counts requests, optionally holds each until released, and answers with a canned result or the live request.
@MainActor
final class RecordingFetch {
  private let live: HandshakeRefresher.SessionFetch
  private let gated: Bool
  private let canned: Result<SessionPayload, PulseError>?
  private var waiting: [CheckedContinuation<Void, Never>] = []
  private(set) var servers: [ServerID] = []
  private(set) var credentials: [String] = []

  init(live: @escaping HandshakeRefresher.SessionFetch, gated: Bool, canned: Result<SessionPayload, PulseError>?) {
    self.live = live
    self.gated = gated
    self.canned = canned
  }

  var count: Int { servers.count }
  var heldCount: Int { waiting.count }

  func call(_ server: SavedServer, _ credential: DeviceCredential) async -> Result<SessionPayload, PulseError> {
    servers.append(server.id)
    credentials.append(credential.revealForAuthorization())
    if gated { await withCheckedContinuation { waiting.append($0) } }
    if let canned { return canned }
    return await live(server, credential)
  }

  func releaseAll() {
    let all = waiting
    waiting = []
    for continuation in all { continuation.resume() }
  }
}

@MainActor
@Suite("HandshakeRefresher", .serialized, .timeLimit(.minutes(1)))
struct HandshakeRefresherTests {
  // MARK: Bridge

  @Test("The bridge answers only for the push server")
  func bridgeIsPushServerOnly() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    #expect(h.bridge.credential(for: h.lab) == nil)
    h.makePushServer(h.lab)
    #expect(h.bridge.credential(for: h.lab)?.revealForAuthorization() == RefresherHarness.credentialText)
    #expect(h.bridge.credential(for: h.homeServer) == nil)
  }

  // MARK: Triggers through the live request

  @Test("enabled: a credentialled one-shot to the push server records the device block")
  func enabledRecordsDevice() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.refresher.start()
    h.makePushServer(h.lab)
    h.identity.publish(.enabled(h.lab))
    try await h.waitFor { h.store.server(h.lab)?.lastHandshake != nil }
    let record = try #require(h.store.server(h.lab)?.lastHandshake)
    #expect(record.outcome == .known(.compatible))
    #expect(record.at == RefresherHarness.t0)
    #expect(record.device == DeviceWriteHintRecord(ack: true, silence: true, denial: nil, at: RefresherHarness.t0))
    let sent = try await h.credentialledSessions(h.labMock)
    #expect(sent.count == 1)
    #expect(sent.first?.deviceHeader.count == 1)
    #expect(sent.first?.deviceHeader.wellFormed == true)
    #expect(try await h.credentialledSessions(h.homeMock).isEmpty)
  }

  @Test("moved(to:): a one-shot runs; a server write denial is recorded as its denial")
  func movedRecordsDenial() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    try await h.labMock.setWriteDenial(.refused(.untrustedIdentity))
    h.refresher.start()
    h.makePushServer(h.lab)
    h.identity.publish(.moved(from: h.homeServer, to: h.lab))
    try await h.waitFor { h.store.server(h.lab)?.lastHandshake != nil }
    let device = try #require(h.store.server(h.lab)?.lastHandshake?.device)
    #expect(device == DeviceWriteHintRecord(ack: false, silence: false,
                                            denial: WriteDenial.server(.known(.noTrustedIdentity)).stableString,
                                            at: RefresherHarness.t0))
  }

  @Test("The active push server gets a one-shot too, with its device hint recorded")
  func activePushServer() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.makePushServer(h.homeServer)
    h.refresher.request(.enabled)
    try await h.waitFor { h.store.server(h.homeServer)?.lastHandshake?.device != nil }
    #expect(h.store.server(h.homeServer)?.lastHandshake?.device?.ack == true)
  }

  @Test("moved(to: nil), revoked, turnedOff, serverRemoved and statusChanged request nothing")
  func nonRequestingChanges() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.refresher.start()
    h.makePushServer(h.lab)
    for change: DeviceIdentityChange in [.moved(from: h.lab, to: nil), .revoked(h.lab), .turnedOff(h.lab),
                                         .serverRemoved(h.lab), .statusChanged(.on)] {
      h.identity.publish(change)
    }
    await h.settle()
    #expect(h.fetch.count == 0)
  }

  // MARK: Gates

  @Test("launch: runs while the hint is missing, not when fresh, and again at 15 minutes old")
  func launchGate() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    h.refresher.request(.launch)
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)
    #expect(h.store.server(h.lab)?.lastHandshake?.device != nil)

    h.clock.set(RefresherHarness.t0.addingTimeInterval(15 * 60 - 1))
    h.refresher.request(.launch)
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)

    h.clock.set(RefresherHarness.t0.addingTimeInterval(15 * 60))
    h.refresher.request(.launch)
    try await h.drain(h.lab)
    #expect(h.fetch.count == 2)
  }

  @Test("foreground: only for a non-active push server whose handshake is older than 15 minutes")
  func foregroundGate() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.makePushServer(h.homeServer)
    h.refresher.sceneBecameActive()
    await h.settle()
    #expect(h.fetch.count == 0)

    h.makePushServer(h.lab)
    h.refresher.sceneBecameActive()  // never handshaken → due
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)

    h.clock.set(RefresherHarness.t0.addingTimeInterval(14 * 60))
    h.refresher.sceneBecameActive()
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)

    h.clock.set(RefresherHarness.t0.addingTimeInterval(15 * 60))
    h.refresher.sceneBecameActive()
    try await h.drain(h.lab)
    #expect(h.fetch.count == 2)
  }

  @Test("serverRefusal: only while the refused server is still the push server")
  func serverRefusalGate() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    h.refresher.request(.serverRefusal, for: h.homeServer)
    await h.settle()
    #expect(h.fetch.count == 0)
    h.refresher.request(.serverRefusal, for: h.lab)
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)
  }

  @Test("A server-reported refusal reaches a one-shot; a client-observed refusal (crossOrigin) triggers nothing")
  func clientObservedRefusalTriggersNothing() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    let seeded = HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                                 capabilities: ["push", "writes"], at: RefresherHarness.t0,
                                 device: DeviceWriteHintRecord(ack: true, silence: true, denial: nil,
                                                               at: RefresherHarness.t0))
    await h.store.recordHandshake(seeded, for: h.lab)
    let hints = WriteHintStore(store: h.store, identity: h.identity, wallClock: { RefresherHarness.t0 })
    let refresher = h.refresher
    hints.onServerRefusal = { refresher.request(.serverRefusal, for: $0) }

    #expect(await hints.record(.refused(.crossOrigin), on: h.lab))
    #expect(await hints.record(.refused(.proxy), on: h.lab))
    await h.settle()
    #expect(h.fetch.count == 0)

    #expect(await hints.record(.refused(.server(.deviceUnauthorized)), on: h.lab))
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)
  }

  @Test("No push server, an unsaved push server, or no readable credential → no request")
  func noRequestCases() async throws {
    let h = try await RefresherHarness(pairings: false)
    defer { Task { await h.stop() } }
    h.refresher.request(.enabled)
    h.makePushServer(ServerID.make())
    h.refresher.request(.enabled)
    h.makePushServer(h.lab)  // saved, but no credential in the Keychain
    h.refresher.request(.enabled)
    await h.settle()
    #expect(h.fetch.count == 0)
    #expect(try await h.credentialledSessions(h.labMock).isEmpty)
  }

  // MARK: In flight and cancellation

  @Test("One one-shot in flight per server; another server may run alongside")
  func oneInFlightPerServer() async throws {
    let h = try await RefresherHarness(gated: true)
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    h.refresher.request(.enabled)
    h.refresher.request(.moved)
    h.refresher.request(.serverRefusal)
    try await h.waitFor { h.fetch.heldCount == 1 }
    #expect(h.fetch.servers == [h.lab])

    h.makePushServer(h.homeServer)
    h.refresher.request(.enabled)
    try await h.waitFor { h.fetch.heldCount == 2 }
    #expect(h.fetch.servers == [h.lab, h.homeServer])

    h.fetch.releaseAll()
    try await h.drain(h.lab)
    try await h.drain(h.homeServer)
    h.makePushServer(h.lab)
    h.refresher.request(.enabled)
    try await h.waitFor { h.fetch.heldCount == 1 }
    #expect(h.fetch.count == 3)
    h.fetch.releaseAll()
    try await h.drain(h.lab)
  }

  @Test("turnedOff, revoked and moved(from:) cancel the old server's one-shot; nothing is recorded",
        arguments: ["turnedOff", "revoked", "movedFrom"])
  func cancellation(_ kind: String) async throws {
    let h = try await RefresherHarness(gated: true)
    defer { Task { await h.stop() } }
    h.refresher.start()
    h.makePushServer(h.lab)
    h.refresher.request(.enabled)
    try await h.waitFor { h.fetch.heldCount == 1 }
    let change: DeviceIdentityChange = switch kind {
    case "turnedOff": .turnedOff(h.lab)
    case "revoked": .revoked(h.lab)
    default: .moved(from: h.lab, to: nil)
    }
    // The identity is left in place, so only the cancellation can stop the record.
    h.identity.publish(change)
    try await h.waitFor { !h.refresher.isInFlight(h.lab) }
    h.fetch.releaseAll()
    await h.settle()
    try await Task.sleep(for: .milliseconds(300))
    #expect(h.store.server(h.lab)?.lastHandshake == nil)
  }

  // MARK: Failures

  @Test("A failure on the active push server is dropped")
  func activeFailureDropped() async throws {
    let h = try await RefresherHarness(canned: .failure(.timeout))
    defer { Task { await h.stop() } }
    let before = h.store.server(h.homeServer)?.lastHandshake
    h.makePushServer(h.homeServer)
    h.refresher.request(.enabled)
    try await h.drain(h.homeServer)
    #expect(h.fetch.count == 1)
    #expect(h.store.server(h.homeServer)?.lastHandshake == before)
  }

  @Test("A failure on a non-active push server is recorded with no device")
  func nonActiveFailureRecorded() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    try await h.labMock.apply(.unreachable)
    h.makePushServer(h.lab)
    h.refresher.request(.enabled)
    try await h.waitFor { h.store.server(h.lab)?.lastHandshake != nil }
    let record = try #require(h.store.server(h.lab)?.lastHandshake)
    #expect(record.outcome == .known(.unreachable))
    #expect(record.device == nil)
  }

  @Test("The record is skipped when the server is being removed meanwhile")
  func skippedDuringRemoval() async throws {
    let h = try await RefresherHarness(gated: true)
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    h.refresher.request(.enabled)
    try await h.waitFor { h.fetch.heldCount == 1 }

    let participant = HoldingParticipant()
    h.store.register(removalParticipant: participant)
    let removal = Task { await h.store.remove(h.lab) }
    for _ in 0..<10_000 where !participant.isHolding { await Task.yield() }
    try #require(participant.isHolding)
    #expect(h.store.pendingRemovals.contains(h.lab))

    h.fetch.releaseAll()
    try await h.drain(h.lab)
    #expect(h.store.server(h.lab)?.lastHandshake == nil)
    participant.release()
    await removal.value
  }

  @Test("The record is skipped when the push server changed meanwhile")
  func skippedAfterIdentityChange() async throws {
    let h = try await RefresherHarness(gated: true)
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    h.refresher.request(.enabled)
    try await h.waitFor { h.fetch.heldCount == 1 }
    h.makePushServer(nil)
    h.fetch.releaseAll()
    try await h.drain(h.lab)
    #expect(h.store.server(h.lab)?.lastHandshake == nil)
  }

  // MARK: Secrets

  @Test("The credential never appears in a recorded handshake")
  func noCredentialInRecord() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    h.refresher.request(.enabled)
    try await h.waitFor { h.store.server(h.lab)?.lastHandshake != nil }
    #expect(h.fetch.credentials == [RefresherHarness.credentialText])
    let record = try #require(h.store.server(h.lab)?.lastHandshake)
    let encoded = String(decoding: try JSONEncoder().encode(record), as: UTF8.self)
    #expect(!encoded.contains(RefresherHarness.credentialText))
    #expect(!String(describing: record).contains(RefresherHarness.credentialText))
    let all = String(decoding: try JSONEncoder().encode(h.store.servers.compactMap(\.lastHandshake)), as: UTF8.self)
    #expect(!all.contains(RefresherHarness.credentialText))
  }

  @Test("No log line in the file interpolates the credential, a URL or a base address")
  func noSecretInLogLines() throws {
    let text = try SourceTree.read("Packages/PulseApp/Sources/Glance/HandshakeCredentialBridge.swift")
    let lines = text.components(separatedBy: "\n")
    var logs: [String] = []
    for (index, line) in lines.enumerated() where line.contains("Self.log.") {
      logs.append(line + (index + 1 < lines.count ? lines[index + 1] : ""))
    }
    #expect(logs.count == 2)
    for log in logs {
      for fragment in ["credential", "Credential", "baseURL", "url", "URL", "reveal"] {
        #expect(!log.contains("\\(\(fragment)"), "log interpolates \(fragment): \(log)")
        #expect(!log.contains(fragment + ","), "log mentions \(fragment): \(log)")
      }
    }
  }

  @Test("foreground: a failed handshake is tried again however recent it is")
  func foregroundRetriesAfterAFailure() async throws {
    let h = try await RefresherHarness()
    defer { Task { await h.stop() } }
    h.makePushServer(h.lab)
    await h.store.recordHandshake(
      HandshakeRecord(outcome: .known(.unreachable), contract: nil, capabilities: [], at: RefresherHarness.t0,
                      device: nil), for: h.lab)
    h.refresher.sceneBecameActive()
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)
    // That one succeeded, so the window applies again.
    h.refresher.sceneBecameActive()
    try await h.drain(h.lab)
    #expect(h.fetch.count == 1)
  }
}
