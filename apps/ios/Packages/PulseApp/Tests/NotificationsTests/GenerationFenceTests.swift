import AppShell
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import PulseTestSupport
import Testing
@testable import ConnectionStore
@testable import Notifications

/// The removal fence: a removal bumps the generation, so running and queued jobs stop without writing.
@MainActor
@Suite("Push generation fence", .timeLimit(.minutes(1)))
struct GenerationFenceTests {
  @Test("A fence during an in-flight PUT means the PUT's result writes no record, and the drop is logged")
  func fenceDuringInFlightPUTWritesNoRecord() async throws {
    let since = Date()
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let id = h.serverID
    h.controller.requestRefresh(.retry, origin: .demand)
    #expect(await mainEventually { h.controller.coalescer.inFlight })
    // The PUT is on the wire; its result cannot be handled until this test yields. The fence is synchronous.
    let pairingWritesBefore = h.secure.writeCount(endingWith: "push/pairing")
    await h.controller.prepareRemoval(of: id)
    await h.controller.lane.drain()

    #expect(h.requests(.deviceRegister).count == 1)
    #expect(h.secure.writeCount(endingWith: "push/pairing") == pairingWritesBefore)
    #expect(try h.storedRecord() == nil)
    #expect(h.controller.record == nil)
    #expect(h.published == [.serverRemoved(id)])
    #expect(!h.controller.coalescer.isBusy)
    #expect(try await PushLogReader.contains("push.generation.drop op=refresh.retry", since: since))
    await h.stop()
  }

  @Test("A job that starts while its server is being removed drops at entry")
  func jobForRemovingServerDropsAtEntry() async throws {
    let since = Date()
    let clock = TestClock()
    let h = try await PushMockHarness.start(scenarios: [.deviceRemove: "timeout"], clock: clock)
    try await h.seedAndLocate()
    let id = h.serverID
    let removal = Task { await h.controller.prepareRemoval(of: id) }
    #expect(await clock.waitForSleepers(1))
    #expect(h.controller.removing == [h.key])

    let result = await h.controller.enqueue(.refresh(.retry))
    #expect(result == .dropped(.serverRemoved))
    #expect(h.requests(.deviceRegister).isEmpty)

    await clock.advance(by: Timing.removalCleanup - .seconds(1))
    await removal.value
    #expect(h.published == [.serverRemoved(id)])
    #expect(try await PushLogReader.contains("push.generation.drop op=refresh.retry", since: since))
    await h.stop()
  }
}
