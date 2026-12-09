import AppShell
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import ConnectionStore
@testable import Notifications

/// Turning push off, ending push for a vanished server, and retrying failed attachment deletes.
@MainActor
@Suite("Push turn off", .timeLimit(.minutes(1)))
struct TurnOffTests {
  /// What the coordinator's `turnOff()` does: marks pending, enqueues the job, clears pending when it ends.
  func turnOff(_ c: PushController) {
    c.markTurnOffPending(true)
    c.lane.enqueue { [c] in
      _ = await c.runTurnOff()
      c.markTurnOffPending(false)
    }
  }

  @Test("Turning off with the server unreachable deletes locally, cleans up, publishes turnedOff and warns")
  func turnOffUnreachableDeletesCleansUpPublishesAndWarns() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let id = h.serverID
    try await h.mock.apply(.unreachable)
    turnOff(h.controller)
    await h.controller.lane.drain()

    #expect(try h.pairingStore.credential(for: id) == nil)
    #expect(try h.storedRecord() == nil)
    #expect(h.controller.record == nil)
    #expect(h.controller.machine.server == nil)
    #expect(h.controller.machine.phase == .off)
    #expect(h.events == ["cleanUp", "published"])
    #expect(h.published == [.turnedOff(id)])
    #expect(h.defaults.value.epochs.last?.server == nil)
    #expect(h.defaults.value.pendingWarnings.map(\.kind) == [.oldServerMaySend(nickname: "pulse-a")])
    #expect(h.notices.current?.tone == .warn)
    #expect(!h.controller.turnOffPending)
    await h.stop()
  }

  @Test("A 401 on the turn-off DELETE counts as unregistered: no warning")
  func turnOff401CountsAsUnregistered() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let id = h.serverID
    try await h.mock.setDeviceRevoked(true)
    turnOff(h.controller)
    await h.controller.lane.drain()

    #expect(h.requests(.deviceRemove).map(\.status) == [401])
    #expect(h.published == [.turnedOff(id)])
    #expect(h.defaults.value.pendingWarnings.isEmpty)
    #expect(try h.pairingStore.credential(for: id) == nil)
    await h.stop()
  }

  @Test("turnOffPending stays true while the job is queued or running, and clears when it ends")
  func turnOffPendingTrueUntilJobEnds() async throws {
    let h = try await PushMockHarness.start(scenarios: [.deviceRemove: "timeout"], pushHold: .milliseconds(300))
    try await h.seedAndLocate()
    #expect(!h.controller.turnOffPending)
    turnOff(h.controller)
    #expect(h.controller.turnOffPending)
    #expect(await mainWithin { h.requests(.deviceRemove).count == 1 })
    #expect(h.controller.turnOffPending)
    await h.controller.lane.drain()
    #expect(!h.controller.turnOffPending)
    #expect(h.published == [.turnedOff(h.serverID)])
    await h.stop()
  }

  @Test("finishVanished ends push for the server with no network request")
  func finishVanishedEndsPushWithoutNetwork() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let id = h.serverID
    // Only push-device routes count: the store's own session handshake may land at any time.
    func deviceRequests() -> Int { h.requests(.deviceRegister).count + h.requests(.deviceRemove).count }
    let before = deviceRequests()
    await h.controller.finishVanished(h.key)

    #expect(deviceRequests() == before)
    #expect(h.published == [.serverRemoved(id)])
    #expect(h.defaults.value.pendingWarnings.isEmpty)
    #expect(try h.pairingStore.credential(for: id) == nil)
    #expect(h.controller.machine.server == nil)

    // Another server: nothing.
    await h.controller.finishVanished(PushServerKey(raw: UUID()))
    #expect(h.published.count == 1)
    await h.stop()
  }

  @Test("retryUndeleted deletes what it can and forgets those servers")
  func retryUndeletedClearsOnSuccess() async throws {
    let secure = InMemorySecureStore()
    let suite = "test.push.\(UUID().uuidString)"
    defer { UserDefaults().removePersistentDomain(forName: suite) }
    let platform = StubPlatform.make(wallClock: { PushMockHarness.now }, suiteName: suite)
    let c = PushController(
      store: ConnectionStore.inMemory(),
      pairingStore: PairingStore(attachments: ServerAttachmentStore(secureStore: secure)),
      pushDefaultsStore: PushDefaultsStore(defaults: platform.defaults), notices: NoticeCenter(), platform: platform,
      background: BackgroundRefresh(scheduler: platform.scheduler, wallClock: platform.wallClock))
    let server = ServerID(raw: UUID())
    try PairingFixtures.seedPairing(store: c.pairingStore, server: server)
    for _ in 0..<4 { secure.failNext(.delete, with: -25_308) }
    _ = await c.execute(.deleteAttachments(PushServerKey(server)), phase: .off, ticket: Ticket(generation: 0), op: "t")
    #expect(c.undeleted == [PushServerKey(server)])

    // Still failing: kept.
    for _ in 0..<2 { secure.failNext(.delete, with: -25_308) }
    c.retryUndeleted()
    #expect(c.undeleted == [PushServerKey(server)])

    c.retryUndeleted()
    #expect(c.undeleted.isEmpty)
    #expect(try c.pairingStore.credential(for: server) == nil)
    #expect(try c.pairingStore.record(for: server) == nil)
  }
}
