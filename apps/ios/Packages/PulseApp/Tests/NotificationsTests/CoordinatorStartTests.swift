import AppShell
@testable import ConnectionStore
import Foundation
import Monitoring
import NotificationsCore
import Onboarding
import PulseKit
import PulseMock
import PulseTestSupport
import Testing
@testable import Notifications

@Suite("CoordinatorStart", .timeLimit(.minutes(1)))
@MainActor
struct CoordinatorStartTests {
  @Test("A second start() waits for the first run and repeats nothing")
  func startTwiceRunsOnce() async throws {
    let registrar = StubRemoteRegistrar(token: StubPlatform.placeholderToken)
    let h = try await CoordinatorHarness.start(registrar: registrar) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    let c = h.coordinator
    async let first: Void = c.start()
    async let second: Void = c.start()
    _ = await (first, second)
    await c.start()
    #expect(c.isStarted)
    #expect(registrar.registerCount == 1)
    #expect(h.center.calls.categoryIDs.count == 1)
  }

  @Test("waitUntilStarted() returns once the pairing is located")
  func waitUntilStartedReturnsAfterLocate() async throws {
    let h = try await CoordinatorHarness.start { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    var locatedAtRelease: ServerID?
    var released = false
    let waiter = Task { @MainActor in
      await h.controller.waitUntilStarted()
      locatedAtRelease = h.controller.server?.id
      released = true
    }
    for _ in 0..<50 { await Task.yield() }
    #expect(!released)
    await h.coordinator.start()
    await waiter.value
    #expect(released)
    #expect(locatedAtRelease == h.serverID)
  }

  @Test("An activation before start() runs once start-up finishes")
  func earlyActivationAppliedAfterStart() async throws {
    // The confirmed fixture's last refresh is long before the harness's wall clock, so an activation refreshes.
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    h.coordinator.sceneBecameActive()
    #expect(h.coordinator.pendingActivation)
    #expect(h.requests(.deviceRegister).isEmpty)
    await h.coordinator.start()
    #expect(!h.coordinator.pendingActivation)
    #expect(h.coordinator.isForeground)
    await h.drain()
    #expect(await mainWithin { h.requests(.deviceRegister).count == 1 })
  }

  @Test("No activation before start() means no refresh at start-up")
  func noActivationNoRefresh() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    await h.coordinator.start()
    await h.drain()
    #expect(h.requests(.deviceRegister).isEmpty)
  }

  @Test("A reinstall (empty epoch log) seeds the log with the located server since distantPast")
  func reinstallSeedsEmptyEpochLog() async throws {
    let h = try await CoordinatorHarness.start { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    #expect(h.coordinator.pushEpochs.isEmpty)
    await h.coordinator.start()
    #expect(h.coordinator.pushEpochs == [PushEpoch(server: h.key, since: .distantPast)])
    #expect(h.controller.server?.id == h.serverID)
    #expect(h.coordinator.identity.identity?.server == h.serverID)
  }

  @Test("A pairing that outlived its epoch is deleted with a best-effort DELETE and push stays off")
  func leftoverPairingRemoved() async throws {
    let since = Date(timeIntervalSince1970: 1_805_000_000)
    let h = try await CoordinatorHarness.start { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
      seedDefaults(base) { $0.epochs = [PushEpoch(server: nil, since: since)] }
    }
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    await h.drain()
    #expect(h.controller.server == nil)
    #expect(h.coordinator.identity.identity == nil)
    #expect(try h.pairingStore.credential(for: h.serverID) == nil)
    #expect(try h.pairingStore.record(for: h.serverID) == nil)
    #expect(await mainWithin { h.requests(.deviceRemove).count == 1 })
    #expect(h.coordinator.pushEpochs == [PushEpoch(server: nil, since: since)])
  }

  @Test("An orphan credential (no record) is deleted at start-up")
  func orphanDeleted() async throws {
    let h = try await CoordinatorHarness.start { base in
      try base.store.attachments.set(Data(PairingFixtures.credentialText.utf8), for: PairingStore.credentialKey,
                                     namespace: PairingStore.namespace, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    await h.drain()
    #expect(h.controller.server == nil)
    #expect(try h.store.attachments.get(PairingStore.credentialKey, namespace: PairingStore.namespace,
                                        server: h.serverID) == nil)
    #expect(await mainWithin { h.requests(.deviceRemove).count == 1 })
  }

  @Test("A store that never loads is waited for 5 s, then nothing is located")
  func storeLoadTimeoutLocatesNothing() async throws {
    let started = Date()
    let clock = TestClock()
    let suiteName = "t.\(UUID())"
    defer { UserDefaults().removePersistentDomain(forName: suiteName) }
    let store = ConnectionStore(dependencies: .inMemory(store: InMemorySecureStore(), clock: ContinuousClock(),
                                                        transport: .httpsOnly))
    let platform = StubPlatform.make(clock: clock, suiteName: suiteName)
    let coordinator = NotificationsModule.install(
      store: store,
      onboarding: OnboardingCoordinator(store: store, pipeline: AddServerPipeline(store: store, probe: PulseServerProbe(store: store)),
                                        broker: LinkParameterBroker(),
                                        makeScanner: { StubCodeScanner(payloads: []) }),
      router: Router(store: store, routes: RouteRegistry()), monitoring: MonitoringCoordinator(store: store),
      notices: NoticeCenter(), otherModalPresented: { false }, platform: platform)
    let run = Task { @MainActor in await coordinator.start() }
    #expect(await clock.waitForSleepers(1))
    #expect(!coordinator.isStarted)
    await clock.advance(by: .seconds(5))
    await run.value
    #expect(coordinator.isStarted)
    #expect(coordinator.controller.server == nil)
    #expect(coordinator.status == .off)
    #expect(try await PushLogReader.contains("op=locate.timeout", since: started))
  }

  @Test("The APNs registrar is asked for a token only when a pairing is located")
  func registrarCalledWhenLocated() async throws {
    let paired = StubRemoteRegistrar(token: StubPlatform.placeholderToken)
    let h = try await CoordinatorHarness.start(registrar: paired) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    #expect(paired.registerCount == 1)

    let unpaired = StubRemoteRegistrar(token: StubPlatform.placeholderToken)
    let off = try await CoordinatorHarness.start(registrar: unpaired)
    defer { Task { await off.stop() } }
    await off.coordinator.start()
    #expect(unpaired.registerCount == 0)
  }

  @Test("The pending removed notice and every pending warning are posted at start-up")
  func pendingNoticesRepostedAtStart() async throws {
    let at = Date(timeIntervalSince1970: 1_805_000_000)
    let w1 = PushWarning(id: UUID(), kind: .oldServerMaySend(nickname: "pulse-a"), at: at)
    let w2 = PushWarning(id: UUID(), kind: .oldServerMaySend(nickname: "pulse-b"), at: at)
    let h = try await CoordinatorHarness.start { base in
      seedDefaults(base) {
        $0.pendingRemovedNotice = RemovedNotice(nickname: "pulse-a", at: at)
        $0.pendingWarnings = [w1, w2]
      }
    }
    defer { Task { await h.stop() } }
    #expect(h.notices.notices.isEmpty)
    await h.coordinator.start()
    let ids = Set(h.notices.notices.map(\.id))
    #expect(ids == [NotificationNotices.removedID, NotificationNotices.warningID(w1.id),
                    NotificationNotices.warningID(w2.id)])
    #expect(h.coordinator.status == .removedByServer)
  }

  @Test("A held tap is released ready after start-up and attributed to the push server")
  func heldTapReleasedReadyAndAttributed() async throws {
    let h = try await CoordinatorHarness.start { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
    }
    defer { Task { await h.stop() } }
    let buffer = PendingResponseBuffer(clock: ContinuousClock(), hold: .seconds(30))
    h.coordinator.adopt(buffer)
    #expect(!buffer.isReady)
    await h.coordinator.start()
    #expect(buffer.isReady)
    #expect(h.coordinator.currentAttribution(for: PushMockHarness.now) == .pushServer(h.key))
  }
}
