@testable import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import PulseKit
import PulseTestSupport
import Security
import Testing
@testable import Glance
@testable import Notifications

/// A started in-memory store (Home active, Lab with a seeded handshake carrying a device hint, Spare), a real
/// identity provider and hint store, a temporary container and a recording reloader behind a coalescer.
@MainActor
final class MirrorHarness {
  nonisolated static let t0 = Date(timeIntervalSince1970: 1_767_225_600)
  nonisolated static let now = Date(timeIntervalSince1970: 1_767_229_200)
  nonisolated static let device = DeviceWriteHintRecord(ack: false, silence: false, denial: "server:capability-false",
                                                        at: t0)

  let store: ConnectionStore
  let identity: DeviceIdentityProvider
  let hints: WriteHintStore
  let groupStore: GroupStore
  let container: URL
  let reloader = RecordingReloader()
  let reloadClock = TestClock()
  let clock = TestClock()
  let coalescer: WidgetReloadCoalescer
  let publisher: MirrorPublisher
  let homeServer: ServerID
  let lab: ServerID
  let spare: ServerID

  init(debugTransport: GroupMirror.DebugTransport? = nil, start: Bool = true) async {
    store = ConnectionStore.inMemory(servers: [
      (baseURL: URL(string: "https://127.0.0.1:9")!, nickname: "Home"),
      (baseURL: URL(string: "https://127.0.0.1:19")!, nickname: "Lab"),
      (baseURL: URL(string: "https://127.0.0.1:29")!, nickname: "Spare"),
    ], clock: TestClock())
    await store.start()
    homeServer = store.servers.first { $0.nickname == "Home" }!.id
    lab = store.servers.first { $0.nickname == "Lab" }!.id
    spare = store.servers.first { $0.nickname == "Spare" }!.id
    // Home's launch handshake fails (nothing listens) and is recorded; wait for it so it cannot land mid-test.
    let homeID = homeServer
    for _ in 0..<500 where store.server(homeID)?.lastHandshake == nil {
      try? await Task.sleep(for: .milliseconds(10))
    }
    await store.recordHandshake(
      HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                      capabilities: ["push", "writes"], at: Self.t0, device: Self.device), for: lab)
    identity = DeviceIdentityProvider(
      pairingStore: PairingStore(attachments: ServerAttachmentStore(secureStore: InMemorySecureStore())))
    hints = WriteHintStore(store: store, identity: identity, wallClock: { MirrorHarness.now })
    container = FileManager.default.temporaryDirectory
      .appending(path: "mirror-\(UUID().uuidString)", directoryHint: .isDirectory)
    groupStore = GroupStore(resolution: .entitlement(container))
    coalescer = WidgetReloadCoalescer(reloader: reloader, clock: reloadClock)
    publisher = MirrorPublisher(store: store, identity: identity, hints: hints, groupStore: groupStore,
                                reloader: coalescer, clock: clock, wallClock: { MirrorHarness.now },
                                debugTransport: debugTransport)
    if start {
      publisher.start()
      await flush()
    }
  }

  func makePushServer(_ server: ServerID?) {
    identity.update(server.map {
      DeviceIdentity(server: $0, deviceID: DeviceID(validating: "dev_AAAAAAAAAAA")!, displayName: "iPhone",
                     status: .on, environment: .sandbox, lastRefreshAt: nil)
    })
  }

  func settle() async {
    for _ in 0..<200 { await Task.yield() }
  }

  /// Lets observation schedule the debounce, fires it, and waits for the publish.
  func flush() async {
    await settle()
    if publisher.hasPendingPublish {
      _ = await clock.waitForSleepers(1)
      await clock.advance(by: MirrorPublisher.debounce)
      for _ in 0..<10_000 where publisher.hasPendingPublish { await Task.yield() }
    }
    await publisher.settled()
  }

  /// Closes the coalescer's open windows (no trailing reload pending) so the next request reloads at once.
  func closeReloadWindows() async {
    await settle()
    await reloadClock.advance(by: GlanceTiming.appReloadCoalesce)
    await settle()
  }

  func fileMirror() throws -> GroupMirror {
    let data = try Data(contentsOf: container.appending(path: GroupPaths.mirror))
    guard case .value(let mirror) = GroupFiles.decode(GroupMirror.self, from: data) else {
      throw CocoaError(.fileReadCorruptFile)
    }
    return mirror
  }
}

@MainActor
@Suite("MirrorPublisher", .timeLimit(.minutes(1)))
struct MirrorPublisherTests {
  // MARK: derive

  static func saved(_ nickname: String, handshake: HandshakeRecord? = nil) -> SavedServer {
    SavedServer(id: ServerID.make(), baseURL: URL(string: "https://\(nickname.lowercased()).example.com")!,
                nickname: nickname, lastHandshake: handshake)
  }

  @Test("derive copies servers in order with their handshakes, but never the device hint")
  func deriveServers() throws {
    let handshake = HandshakeRecord(outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 2),
                                    capabilities: ["push", "writes"], at: MirrorHarness.t0,
                                    device: MirrorHarness.device)
    let a = Self.saved("Alpha", handshake: handshake)
    let b = Self.saved("Beta")
    let mirror = MirrorPublisher.derive(servers: [a, b], pendingRemovals: [], activeID: b.id, pushServerID: a.id,
                                        hints: [:], now: MirrorHarness.now, debugTransport: nil)
    #expect(mirror.formatVersion == GroupMirror.formatVersion)
    #expect(mirror.servers.map(\.id) == [GlanceServerKey(a.id), GlanceServerKey(b.id)])
    #expect(mirror.servers.map(\.nickname) == ["Alpha", "Beta"])
    #expect(mirror.servers[0].baseURL == a.baseURL)
    #expect(mirror.servers[0].handshake == MirroredHandshake(outcome: "compatible",
                                                             contract: ContractVersion(major: 1, minor: 2),
                                                             capabilities: ["push", "writes"], at: MirrorHarness.t0))
    #expect(mirror.servers[1].handshake == nil)
    #expect(mirror.activeID == GlanceServerKey(b.id))
    #expect(mirror.pushServerID == GlanceServerKey(a.id))
    #expect(mirror.publishedAt == MirrorHarness.now)
    #expect(mirror.debugTransport == nil)
    #expect(mirror.writeHints.isEmpty)
    // The device hint never rides inside the mirrored handshake.
    let encoded = String(decoding: try GroupFiles.encode(mirror), as: UTF8.self)
    #expect(!encoded.contains("capability-false"))
    #expect(!encoded.contains("\"device\""))
  }

  @Test("derive drops servers in pendingRemovals, and their hints, active and push")
  func derivePendingRemovals() {
    let a = Self.saved("Alpha")
    let b = Self.saved("Beta")
    let hint = DeviceWriteHint(ack: true, silence: true, denial: nil, at: MirrorHarness.t0)
    let mirror = MirrorPublisher.derive(servers: [a, b], pendingRemovals: [b.id], activeID: b.id,
                                        pushServerID: b.id,
                                        hints: [GlanceServerKey(a.id): hint, GlanceServerKey(b.id): hint],
                                        now: MirrorHarness.now, debugTransport: nil)
    #expect(mirror.servers.map(\.id) == [GlanceServerKey(a.id)])
    #expect(mirror.activeID == nil)
    #expect(mirror.pushServerID == nil)
    #expect(mirror.writeHints == [GlanceServerKey(a.id).description: hint])
  }

  @Test("derive: active and push are nil when not saved; hints for unsaved servers are dropped")
  func deriveUnsaved() {
    let a = Self.saved("Alpha")
    let stranger = ServerID.make()
    let hint = DeviceWriteHint(ack: false, silence: false, denial: .unsupported, at: MirrorHarness.t0)
    let mirror = MirrorPublisher.derive(servers: [a], pendingRemovals: [], activeID: stranger,
                                        pushServerID: stranger, hints: [GlanceServerKey(stranger): hint],
                                        now: MirrorHarness.now,
                                        debugTransport: .init(mockBaseURLs: [URL(string: "http://127.0.0.1:8080")!]))
    #expect(mirror.activeID == nil)
    #expect(mirror.pushServerID == nil)
    #expect(mirror.writeHints.isEmpty)
    #expect(mirror.debugTransport?.mockBaseURLs == [URL(string: "http://127.0.0.1:8080")!])
  }

  // MARK: publish

  @Test("start publishes once the store is loaded, and the file decodes")
  func launchPublish() async throws {
    let h = await MirrorHarness()
    #expect(h.publisher.writeCount == 1)
    let mirror = try h.fileMirror()
    // Compare through the codec: real-clock handshake dates lose sub-microsecond bits in seconds-since-1970.
    let published = try #require(h.publisher.lastPublished)
    #expect(GroupFiles.decode(GroupMirror.self, from: try GroupFiles.encode(published)) == .value(mirror))
    #expect(mirror.servers.map(\.nickname) == ["Home", "Lab", "Spare"])
    #expect(mirror.activeID == GlanceServerKey(h.homeServer))
    #expect(mirror.pushServerID == nil)
    #expect(mirror.writeHints == [GlanceServerKey(h.lab).description: DeviceWriteHint(MirrorHarness.device)])
    #expect(mirror.servers.first { $0.id == GlanceServerKey(h.lab) }?.handshake?.outcome == "compatible")
    // First publish is structural.
    #expect(h.reloader.count(.allTimelines) == 1)
    #expect(h.reloader.count(.allControls) == 1)
  }

  @Test("No publish before the store is loaded")
  func noPublishBeforeLoaded() async throws {
    let store = ConnectionStore.inMemory(servers: [(baseURL: URL(string: "https://127.0.0.1:9")!, nickname: "Home")],
                                         clock: TestClock())
    let identity = DeviceIdentityProvider(
      pairingStore: PairingStore(attachments: ServerAttachmentStore(secureStore: InMemorySecureStore())))
    let hints = WriteHintStore(store: store, identity: identity, wallClock: { MirrorHarness.now })
    let dir = FileManager.default.temporaryDirectory.appending(path: "mirror-\(UUID().uuidString)")
    let publisher = MirrorPublisher(store: store, identity: identity, hints: hints,
                                    groupStore: GroupStore(resolution: .entitlement(dir)),
                                    reloader: WidgetReloadCoalescer(reloader: RecordingReloader(), clock: TestClock()),
                                    clock: TestClock(), wallClock: { MirrorHarness.now }, debugTransport: nil)
    publisher.start()
    await publisher.publishNow()
    #expect(publisher.writeCount == 0)
    #expect(!FileManager.default.fileExists(atPath: dir.appending(path: GroupPaths.mirror).path))
  }

  @Test("No container: publishing is a no-op")
  func noContainer() async {
    let h = await MirrorHarness(start: false)
    let publisher = MirrorPublisher(store: h.store, identity: h.identity, hints: h.hints, groupStore: nil,
                                    reloader: h.coalescer, clock: h.clock, wallClock: { MirrorHarness.now },
                                    debugTransport: nil)
    await publisher.publishNow()
    #expect(publisher.writeCount == 0)
    #expect(publisher.lastPublished == nil)
  }

  @Test("A failed load does not wipe a mirror that lists servers")
  func failedLoadKeepsMirror() async throws {
    let dir = FileManager.default.temporaryDirectory.appending(path: "mirror-\(UUID().uuidString)")
    let groupStore = GroupStore(resolution: .entitlement(dir))
    let existing = MirrorPublisher.derive(servers: [Self.saved("Alpha")], pendingRemovals: [], activeID: nil,
                                          pushServerID: nil, hints: [:], now: MirrorHarness.t0, debugTransport: nil)
    try await groupStore.writeMirror(existing)

    let secure = InMemorySecureStore.seeded(servers: [(baseURL: URL(string: "https://127.0.0.1:9")!,
                                                       nickname: "Home")])
    secure.failNext(.read, with: errSecInteractionNotAllowed)
    let store = ConnectionStore(dependencies: .inMemory(store: secure, clock: TestClock(), transport: .httpsOnly))
    await store.start()
    #expect(store.isLoaded)
    #expect(store.servers.isEmpty)
    #expect(store.lastStoreError != nil)

    let identity = DeviceIdentityProvider(
      pairingStore: PairingStore(attachments: ServerAttachmentStore(secureStore: InMemorySecureStore())))
    let publisher = MirrorPublisher(store: store, identity: identity,
                                    hints: WriteHintStore(store: store, identity: identity,
                                                          wallClock: { MirrorHarness.now }),
                                    groupStore: groupStore,
                                    reloader: WidgetReloadCoalescer(reloader: RecordingReloader(), clock: TestClock()),
                                    clock: TestClock(), wallClock: { MirrorHarness.now }, debugTransport: nil)
    publisher.start()
    await publisher.publishNow()
    #expect(publisher.writeCount == 0)
    #expect(await groupStore.readMirror() == existing)
  }

  @Test("20 store changes inside the debounce window give exactly one write, and the file always decodes")
  func debounceCoalesces() async throws {
    let h = await MirrorHarness()
    #expect(h.publisher.writeCount == 1)
    for i in 0..<20 {
      await h.store.rename(h.spare, to: "Spare \(i)")
      _ = try h.fileMirror()
    }
    await h.settle()
    #expect(h.publisher.writeCount == 1)
    #expect(h.publisher.hasPendingPublish)
    await h.flush()
    #expect(h.publisher.writeCount == 2)
    #expect(try h.fileMirror().servers.map(\.nickname) == ["Home", "Lab", "Spare 19"])
  }

  @Test("An unchanged state writes nothing")
  func unchangedNoWrite() async {
    let h = await MirrorHarness()
    await h.publisher.publishNow()
    h.publisher.setNeedsPublish()
    await h.flush()
    #expect(h.publisher.writeCount == 1)
  }

  @Test("A structural change (active switch) reloads everything")
  func structuralReloadAll() async throws {
    let h = await MirrorHarness()
    await h.closeReloadWindows()
    await h.store.switchTo(h.lab)
    await h.flush()
    #expect(h.publisher.writeCount == 2)
    #expect(try h.fileMirror().activeID == GlanceServerKey(h.lab))
    #expect(h.reloader.count(.allTimelines) == 2)
    #expect(h.reloader.count(.allControls) == 2)
  }

  @Test("A push server change is structural")
  func pushServerStructural() async throws {
    let h = await MirrorHarness()
    h.makePushServer(h.lab)
    await h.flush()
    #expect(try h.fileMirror().pushServerID == GlanceServerKey(h.lab))
    #expect(h.reloader.count(.allTimelines) == 2)
  }

  @Test("A hint-only change asks for a coalesced reload, not a full one")
  func hintOnlyRequest() async throws {
    let h = await MirrorHarness()
    await h.closeReloadWindows()
    #expect(await h.hints.record(.refused(.crossOrigin), on: h.lab))
    await h.flush()
    #expect(h.publisher.writeCount == 2)
    #expect(try h.fileMirror().writeHints[GlanceServerKey(h.lab).description]?.denial == .crossOrigin)
    #expect(h.reloader.count(.allTimelines) == 1)
    #expect(h.reloader.count(.timelines(GlanceWidgetKind.home.rawValue)) == 1)
    #expect(h.reloader.count(.timelines(GlanceWidgetKind.lock.rawValue)) == 1)
    #expect(h.reloader.count(.controls(GlanceWidgetKind.firingControl.rawValue)) == 1)
  }

  @Test("A removal in progress drops the server from the next mirror")
  func pendingRemovalExcluded() async throws {
    let h = await MirrorHarness()
    await h.store.remove(h.spare)
    await h.flush()
    #expect(try h.fileMirror().servers.map(\.id).contains(GlanceServerKey(h.spare)) == false)
  }

  @Test("Orphan caches are swept after a publish")
  func sweepsOrphans() async throws {
    let h = await MirrorHarness(start: false)
    let stranger = GlanceServerKey(ServerID.make())
    let path = h.container.appending(path: GroupPaths.cache(.app, server: stranger))
    try GroupFiles.write(Data("{}".utf8), to: path)
    h.publisher.start()
    await h.flush()
    #expect(!FileManager.default.fileExists(atPath: path.path))
  }

  @Test("A write failure is kept in lastError and nothing reloads")
  func writeFailure() async throws {
    let h = await MirrorHarness(start: false)
    let file = FileManager.default.temporaryDirectory.appending(path: "mirror-file-\(UUID().uuidString)")
    try Data("x".utf8).write(to: file)
    let publisher = MirrorPublisher(store: h.store, identity: h.identity, hints: h.hints,
                                    groupStore: GroupStore(resolution: .entitlement(file)),
                                    reloader: h.coalescer, clock: h.clock, wallClock: { MirrorHarness.now },
                                    debugTransport: nil)
    await publisher.publishNow()
    #expect(publisher.lastError != nil)
    #expect(publisher.lastPublished == nil)
    #expect(h.reloader.calls.isEmpty)
  }

  #if DEBUG
  @Test("DEBUG: debugTransport from the dependencies is mirrored")
  func debugTransport() async throws {
    let transport = GroupMirror.DebugTransport(mockBaseURLs: [URL(string: "http://127.0.0.1:8123")!])
    let h = await MirrorHarness(debugTransport: transport)
    #expect(try h.fileMirror().debugTransport == transport)
  }
  #endif

  // MARK: follows

  @Test("publishFollows keeps saved servers only, sorted by startedAt, and skips unchanged lists")
  func follows() async throws {
    let h = await MirrorHarness()
    let lab = GlanceServerKey(h.lab)
    let late = MirroredFollow(server: lab, fingerprint: "0000000000000002", activityID: "b",
                              startedAt: MirrorHarness.now, lastUpdateAt: nil)
    let early = MirroredFollow(server: lab, fingerprint: "0000000000000001", activityID: "a",
                               startedAt: MirrorHarness.t0, lastUpdateAt: nil)
    let unsaved = MirroredFollow(server: GlanceServerKey(ServerID.make()), fingerprint: "0000000000000003",
                                 activityID: "c", startedAt: MirrorHarness.t0, lastUpdateAt: nil)
    await h.publisher.publishFollows([late, unsaved, early])
    #expect(h.publisher.followsWriteCount == 1)
    #expect(await h.groupStore.readFollows()?.follows == [early, late])
    await h.publisher.publishFollows([early, late])
    #expect(h.publisher.followsWriteCount == 1)
    await h.publisher.publishFollows([])
    #expect(h.publisher.followsWriteCount == 2)
    #expect(await h.groupStore.readFollows()?.follows == [])
  }
}
