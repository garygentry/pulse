import AppShell
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import ConnectionStore
@testable import Notifications

/// The non-network effects and helpers of the push controller.
@MainActor
@Suite("PushController effects", .timeLimit(.minutes(1)))
struct PushControllerEffectsTests {
  /// A controller over `secure`, with an unstarted store (no network).
  func controller(over secure: InMemorySecureStore) -> PushController {
    let suite = "test.push.\(UUID().uuidString)"
    let platform = StubPlatform.make(wallClock: { PushMockHarness.now }, suiteName: suite)
    return PushController(
      store: ConnectionStore.inMemory(), pairingStore: PairingStore(attachments: ServerAttachmentStore(secureStore: secure)),
      pushDefaultsStore: PushDefaultsStore(defaults: platform.defaults), notices: NoticeCenter(), platform: platform,
      background: BackgroundRefresh(scheduler: platform.scheduler, wallClock: platform.wallClock))
  }

  @Test("deleteAttachments retries once, then remembers the server as undeleted")
  func deleteAttachmentsRetriesThenUndeleted() async throws {
    let secure = InMemorySecureStore()
    let c = controller(over: secure)
    let failing = ServerID(raw: UUID())
    try PairingFixtures.seedPairing(store: c.pairingStore, server: failing)
    for _ in 0..<4 { secure.failNext(.delete, with: -25_308) }
    _ = await c.execute(.deleteAttachments(PushServerKey(failing)), phase: .off, ticket: Ticket(generation: 0), op: "t")
    #expect(c.undeleted == [PushServerKey(failing)])

    let retried = ServerID(raw: UUID())
    try PairingFixtures.seedPairing(store: c.pairingStore, server: retried)
    secure.failNext(.delete, with: -25_308)
    _ = await c.execute(.deleteAttachments(PushServerKey(retried)), phase: .off, ticket: Ticket(generation: 0), op: "t")
    #expect(!c.undeleted.contains(PushServerKey(retried)))
    #expect(try c.pairingStore.credential(for: retried) == nil)
    #expect(try c.pairingStore.record(for: retried) == nil)
  }

  @Test("recordWarning persists the warning, then posts its notice")
  func recordWarningPersistsAndPosts() async throws {
    let h = try await PushMockHarness.start()
    h.controller.recordWarning(h.key)
    let warning = try #require(h.defaults.value.pendingWarnings.first)
    #expect(h.defaults.value.pendingWarnings.count == 1)
    #expect(warning.kind == .oldServerMaySend(nickname: "pulse-a"))
    #expect(warning.at == PushMockHarness.now)
    #expect(h.notices.current?.id == NotificationNotices.warningID(warning.id))
    #expect(h.notices.current?.tone == .warn)
    await h.stop()
  }

  @Test("The removed notice is always persisted, and posted only in the foreground")
  func removedNoticePostedOnlyInForeground() async throws {
    let h = try await PushMockHarness.start()
    h.isForeground = false
    h.controller.postRemovedNotice(h.key)
    #expect(h.defaults.value.pendingRemovedNotice == RemovedNotice(nickname: "pulse-a", at: PushMockHarness.now))
    #expect(!h.events.contains("postRemovedNotice"))

    h.isForeground = true
    h.controller.postRemovedNotice(h.key)
    #expect(h.events == ["postRemovedNotice"])
    #expect(PushController.removedNoticeID == NotificationNotices.removedID)
    await h.stop()
  }

  @Test("A failed record write sets storageFault; the next successful write clears it")
  func storageFaultSetAndCleared() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let saved = try #require(try h.storedRecord())
    try h.store.attachments.remove(PairingStore.pairingKey, namespace: PairingStore.namespace, server: h.serverID)
    #expect(h.controller.mutateRecord("test") { $0.needsRefresh = true } == false)
    #expect(h.controller.storageFault == true)

    try h.pairingStore.update(saved, for: h.serverID)
    #expect(h.controller.mutateRecord("test") { $0.needsRefresh = true } == true)
    #expect(h.controller.storageFault == false)
    #expect(try h.storedRecord()?.needsRefresh == true)
    await h.stop()
  }

  @Test("A 401 on DELETE counts as unregistered; another failure does not")
  func unregister401CountsAsSuccess() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    try await h.mock.setDeviceRevoked(true)
    #expect(await h.controller.unregister(h.key, cause: "turnOff", ticket: Ticket(generation: 0)) == true)
    #expect(h.requests(.deviceRemove).last?.status == 401)

    try await h.mock.setDeviceRevoked(false)
    try await h.mock.select(scenario: "server-error", for: .deviceRemove)
    #expect(await h.controller.unregister(h.key, cause: "turnOff", ticket: Ticket(generation: 0)) == false)
    #expect(h.requests(.deviceRemove).count == 2)
    await h.stop()
  }

  @Test("setPreferences saves at once, then sends exactly one PUT with them")
  func setPreferencesSavesThenRequestsOneRefresh() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    let wanted = NotificationPreferences(critical: true, warning: true, info: false)
    h.controller.perform(.setPreferences(wanted))
    #expect(try h.storedRecord()?.preferences == wanted)
    #expect(h.controller.record?.preferences == wanted)
    #expect(h.controller.coalescer.queued == true)
    await h.controller.lane.drain()
    await h.controller.lane.drain()
    #expect(h.requests(.deviceRegister).count == 1)
    #expect(try h.storedRecord()?.confirmedPreferences == wanted)
    await h.stop()
  }
}
