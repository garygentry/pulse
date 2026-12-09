import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

@Suite("CoordinatorActions", .timeLimit(.minutes(1)))
@MainActor
struct CoordinatorActionsTests {
  private func started(_ edit: @escaping (inout PairingRecord) -> Void = { $0.lastRefreshAt = PushMockHarness.now },
                       defaults: @escaping (inout PushDefaults) -> Void = { _ in }) async throws -> CoordinatorHarness {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try seedRecord(base, edit)
      seedDefaults(base, defaults)
    }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    await h.coordinator.start()
    await h.drain()
    return h
  }

  private func noticeIDs(_ h: CoordinatorHarness) -> [String] { h.notices.notices.map(\.id) }

  @Test("turnOff shows turning off until the job ends, then push is off")
  func turnOffIsTurningOffUntilDone() async throws {
    let h = try await started()
    defer { Task { await h.stop() } }
    #expect(!h.coordinator.isTurningOff)
    h.coordinator.turnOff()
    #expect(h.coordinator.isTurningOff)
    h.coordinator.turnOff()   // a second tap is ignored
    await h.drain()
    #expect(!h.coordinator.isTurningOff)
    #expect(h.coordinator.pushServerID == nil)
    #expect(h.coordinator.status == .off)
    #expect(h.requests(.deviceRemove).count == 1)
    #expect(try h.pairingStore.credential(for: h.serverID) == nil)
    // With push off, turnOff does nothing.
    h.coordinator.turnOff()
    #expect(!h.coordinator.isTurningOff)
  }

  @Test("setPreferences is ignored while suspended and when unchanged")
  func setPreferencesIgnoredWhenSuspended() async throws {
    let h = try await started { $0.capabilitySuspended = true }
    defer { Task { await h.stop() } }
    var changed = NotificationPreferences.defaults
    changed.info = false
    h.coordinator.setPreferences(changed)
    await h.drain()
    #expect(h.coordinator.pairingRecord?.preferences == .defaults)
    #expect(h.requests(.deviceRegister).isEmpty)

    let healthy = try await started()
    defer { Task { await healthy.stop() } }
    healthy.coordinator.setPreferences(.defaults)
    await healthy.drain()
    #expect(healthy.requests(.deviceRegister).isEmpty)
    healthy.coordinator.setPreferences(changed)
    #expect(healthy.coordinator.pairingRecord?.preferences == changed)
    await healthy.drain()
    #expect(await mainWithin { healthy.requests(.deviceRegister).count == 1 })
  }

  @Test("A refusal seen in the background posts the removed notice at the next foreground")
  func removedNoticePostedAtNextForeground() async throws {
    let h = try await started()
    defer { Task { await h.stop() } }
    h.coordinator.sceneBecameActive()
    h.coordinator.sceneEnteredBackground()
    h.coordinator.reportCredentialRejected(for: h.serverID)
    await h.drain()
    #expect(h.coordinator.pushServerID == nil)
    #expect(h.coordinator.defaults.pendingRemovedNotice != nil)
    #expect(!noticeIDs(h).contains(NotificationNotices.removedID))
    h.coordinator.sceneBecameActive()
    #expect(noticeIDs(h).filter { $0 == NotificationNotices.removedID }.count == 1)
    // Once per process.
    h.coordinator.sceneBecameActive()
    #expect(noticeIDs(h).filter { $0 == NotificationNotices.removedID }.count == 1)
  }

  @Test("Acknowledging the removed notice clears removedByServer and the banner")
  func acknowledgeClearsRemovedByServer() async throws {
    let h = try await started()
    defer { Task { await h.stop() } }
    h.coordinator.sceneBecameActive()
    h.coordinator.reportCredentialRejected(for: h.serverID)
    await h.drain()
    #expect(h.coordinator.status == .removedByServer)
    #expect(noticeIDs(h).contains(NotificationNotices.removedID))
    h.coordinator.acknowledgeRemovedNotice()
    #expect(h.coordinator.status == .off)
    #expect(h.coordinator.defaults.pendingRemovedNotice == nil)
    #expect(!noticeIDs(h).contains(NotificationNotices.removedID))
  }

  @Test("Dismissing a warning removes it from the defaults and the banner")
  func dismissWarningRemovesPersistedAndBanner() async throws {
    let warning = PushWarning(id: UUID(), kind: .oldServerMaySend(nickname: "pulse-b"), at: PushMockHarness.now)
    let other = PushWarning(id: UUID(), kind: .oldServerMaySend(nickname: "pulse-c"), at: PushMockHarness.now)
    let h = try await started(defaults: { $0.pendingWarnings = [warning, other] })
    defer { Task { await h.stop() } }
    #expect(noticeIDs(h).contains(NotificationNotices.warningID(warning.id)))
    h.coordinator.dismissWarning(id: warning.id)
    #expect(h.coordinator.defaults.pendingWarnings == [other])
    #expect(!noticeIDs(h).contains(NotificationNotices.warningID(warning.id)))
    #expect(noticeIDs(h).contains(NotificationNotices.warningID(other.id)))
  }
}
