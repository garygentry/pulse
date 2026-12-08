import AppShell
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import PulseTestSupport
import Testing
@testable import ConnectionStore
@testable import Notifications

/// The removal participant: a bounded DELETE outside the lane, then the local release.
@MainActor
@Suite("Push removal participant", .timeLimit(.minutes(1)))
struct RemovalParticipantTests {
  @Test("Against a held DELETE, removal ends within the budget, records the warning and publishes serverRemoved")
  func removalAgainstTimeoutFinishesWithinBudget() async throws {
    let clock = TestClock()
    let h = try await PushMockHarness.start(scenarios: [.deviceRemove: "timeout"], clock: clock)
    try await h.seedAndLocate()
    let id = h.serverID
    let started = ContinuousClock.now
    let removal = Task { await h.controller.prepareRemoval(of: id) }
    #expect(await clock.waitForSleepers(1))
    #expect(h.controller.removing == [h.key])
    #expect(await mainWithin { h.requests(.deviceRemove).count == 1 })
    await clock.advance(by: Timing.removalCleanup - .seconds(1))
    await removal.value
    #expect(ContinuousClock.now - started < Timing.removalCleanup)

    #expect(h.published == [.serverRemoved(id)])
    #expect(h.events == ["cleanUp", "published"])
    #expect(h.defaults.value.pendingWarnings.map(\.kind) == [.oldServerMaySend(nickname: "pulse-a")])
    #expect(h.defaults.value.epochs.last?.server == nil)
    #expect(try h.pairingStore.credential(for: id) == nil)
    #expect(try h.storedRecord() == nil)
    #expect(h.controller.machine.server == nil)
    #expect(h.controller.removing.isEmpty)
    await h.stop()
  }

  @Test("A DELETE that succeeds releases the server with no warning")
  func removalOk() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let id = h.serverID
    await h.controller.prepareRemoval(of: id)
    #expect(h.requests(.deviceRemove).map(\.status) == [204])
    #expect(h.published == [.serverRemoved(id)])
    #expect(h.defaults.value.pendingWarnings.isEmpty)
    #expect(try h.pairingStore.credential(for: id) == nil)
    #expect(h.controller.record == nil)
    #expect(h.controller.removing.isEmpty)
    await h.stop()
  }

  @Test("Removing a server that is not the push server does nothing")
  func nonPushServerIsNoOp() async throws {
    let h = try await PushMockHarness.start(extraServers: ["pulse-b"])
    try await h.seedAndLocate()
    let before = h.controller.machine
    await h.controller.prepareRemoval(of: h.server(named: "pulse-b").id)
    #expect(h.controller.machine == before)
    #expect(h.requests(.deviceRemove).isEmpty)
    #expect(h.extraMocks[0].requests.allSatisfy { $0.operation != .deviceRemove })
    #expect(h.published.isEmpty)
    #expect(try h.pairingStore.credential(for: h.serverID) != nil)
    await h.stop()
  }

  @Test("An unreadable credential sends nothing, still releases the server, and records the warning")
  func unreadableCredentialRecordsWarning() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let id = h.serverID
    h.secure.failReads(endingWith: "push/credential")
    await h.controller.prepareRemoval(of: id)
    #expect(h.requests(.deviceRemove).isEmpty)
    #expect(h.published == [.serverRemoved(id)])
    #expect(h.defaults.value.pendingWarnings.map(\.kind) == [.oldServerMaySend(nickname: "pulse-a")])
    #expect(h.controller.machine.server == nil)
    await h.stop()
  }

  @Test("ConnectionStore.remove runs the registered participant before the entry goes")
  func viaStoreRemoveRunsParticipant() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let id = h.serverID
    var listedDuringRemoval: Bool?
    h.onCleanUp = { listedDuringRemoval = h.store.server(id) != nil }
    h.store.register(removalParticipant: PushRemovalParticipant(controller: h.controller))
    await h.store.remove(id)
    #expect(listedDuringRemoval == true)
    #expect(h.requests(.deviceRemove).map(\.status) == [204])
    #expect(h.published == [.serverRemoved(id)])
    #expect(h.defaults.value.pendingWarnings.isEmpty)
    #expect(!h.store.servers.contains { $0.id == id })
    #expect(try h.pairingStore.credential(for: id) == nil)
    await h.stop()
  }
}
