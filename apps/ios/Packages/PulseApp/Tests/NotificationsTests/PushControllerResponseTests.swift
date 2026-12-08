import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

/// How the registration effect handles each PUT outcome, against PulseMock on loopback.
@MainActor
@Suite("PushController responses", .timeLimit(.minutes(1)))
struct PushControllerResponseTests {
  /// Runs one `.retry` refresh to completion.
  func refresh(_ h: PushMockHarness, _ reason: RefreshReason = .retry) async {
    h.controller.requestRefresh(reason, origin: .activation)
    await h.controller.lane.drain()
    await h.controller.lane.drain()
  }

  @Test("A 200 sets every confirmed field, with lastRefreshAt equal to the wall clock")
  func ok200SetsEveryField() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate(confirmed: false)
    await refresh(h)
    let record = try #require(try h.storedRecord())
    #expect(record.confirmedPreferences == .defaults)
    #expect(record.confirmedApnsTokenHex == PairingFixtures.apnsTokenHex)
    #expect(record.environment == .sandbox)
    #expect(record.needsRefresh == false)
    #expect(record.registeredAt == PushMockHarness.now)
    #expect(record.lastRefreshAt == PushMockHarness.now)
    #expect(record.lastRefreshAttemptAt == PushMockHarness.now)
    #expect(record.lastError == nil)
    #expect(record.lastRefreshFailed == false)
    #expect(h.controller.record == record)
    #expect(h.controller.machine.phase == .registered)
    let puts = h.requests(.deviceRegister)
    #expect(puts.count == 1)
    #expect(puts.first?.status == 200)
    #expect(puts.first?.authorization.count == 1)
    let submits = (h.platform.scheduler as? StubBackgroundScheduler)?.submits ?? []
    #expect(submits.last == PushMockHarness.now.addingTimeInterval(Timing.pushBackgroundRefresh.pushSeconds))
    await h.stop()
  }

  @Test("An unknown environment sets needsRefresh; the environmentUnknown refresh clears it")
  func unknownEnvironmentSetsNeedsRefresh() async throws {
    let h = try await PushMockHarness.start(scenarios: [.deviceRegister: "registered-unknown-environment"])
    try await h.seedAndLocate()
    await refresh(h)
    var record = try #require(try h.storedRecord())
    #expect(record.needsRefresh == true)
    #expect(record.environment == .sandbox)
    #expect(record.lastError == nil)

    try await h.mock.select(scenario: "registered", for: .deviceRegister)
    await refresh(h, .environmentUnknown)
    record = try #require(try h.storedRecord())
    #expect(record.needsRefresh == false)
    #expect(h.requests(.deviceRegister).count == 2)
    await h.stop()
  }

  @Test("A 401 deletes the attachments, ends the epoch, cleans up, stores the notice, then publishes .revoked")
  func revoked401RunsSequenceInOrder() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    try await h.mock.setDeviceRevoked(true)
    var seen: [String] = []
    h.onCleanUp = {
      seen.append("cleanUp credentialGone=\((try? h.pairingStore.credential(for: h.serverID)) == nil)")
      seen.append("cleanUp epochNil=\(h.defaults.value.epochs.last.map { $0.server == nil } ?? false)")
      seen.append("cleanUp notice=\(h.defaults.value.pendingRemovedNotice != nil)")
    }
    h.onPublished = { _ in
      seen.append("published credentialGone=\((try? h.pairingStore.credential(for: h.serverID)) == nil)")
      seen.append("published notice=\(h.defaults.value.pendingRemovedNotice != nil)")
    }
    await refresh(h)
    #expect(seen == [
      "cleanUp credentialGone=true", "cleanUp epochNil=true", "cleanUp notice=false",
      "published credentialGone=true", "published notice=true",
    ])
    #expect(h.events == ["cleanUp", "postRemovedNotice", "published"])
    #expect(h.published == [.revoked(h.serverID)])
    #expect(h.defaults.value.pendingRemovedNotice?.nickname == "pulse-a")
    #expect(try h.storedRecord() == nil)
    #expect(h.controller.machine.server == nil)
    #expect(h.controller.machine.phase == .off)
    #expect(h.controller.record == nil)
    await h.stop()
  }

  @Test("A 405 suspends, keeps the credential, and an activation refresh sends nothing")
  func capabilityLost405Suspends() async throws {
    let h = try await PushMockHarness.start()
    try await h.seedAndLocate()
    try await h.mock.setPushCapability(false)
    await refresh(h)
    #expect(h.controller.machine.phase == .suspended)
    #expect(try h.storedRecord()?.capabilitySuspended == true)
    #expect(try h.pairingStore.credential(for: h.serverID) != nil)
    #expect(h.requests(.deviceRegister).count == 1)

    await refresh(h)
    #expect(h.requests(.deviceRegister).count == 1)
    await h.stop()
  }

  @Test("A transient failure keeps the credential and records lastError")
  func transientKeepsCredentialAndSetsLastError() async throws {
    let h = try await PushMockHarness.start(scenarios: [.deviceRegister: "server-error"])
    try await h.seedAndLocate()
    await refresh(h)
    let record = try #require(try h.storedRecord())
    #expect(record.lastError == RegistrationErrorSummary(code: .serverError, at: PushMockHarness.now))
    #expect(record.lastRefreshFailed == true)
    #expect(record.confirmedApnsTokenHex == PairingFixtures.apnsTokenHex)
    #expect(try h.pairingStore.credential(for: h.serverID) != nil)
    #expect(h.controller.machine.phase == .registered)
    await h.stop()
  }

  @Test("No APNs token gives apnsUnavailable and sends nothing")
  func missingTokenGivesApnsUnavailable() async throws {
    let h = try await PushMockHarness.start(registrar: StubRemoteRegistrar(token: nil))
    h.attachSink()
    try await h.seedAndLocate(confirmed: false, token: false)
    await refresh(h)
    let record = try #require(try h.storedRecord())
    #expect(record.lastError?.code == .apnsUnavailable)
    #expect(record.lastRefreshFailed == true)
    #expect(record.lastError?.code.forcesRegistrationFailed == true)
    #expect(h.requests(.deviceRegister).isEmpty)
    #expect(h.controller.machine.phase == .registered)
    await h.stop()
  }

  @Test("A cancelled PUT writes no response field and leaves .registering")
  func cancelledWritesNothing() async throws {
    let h = try await PushMockHarness.start(scenarios: [.deviceRegister: "timeout"])
    try await h.seedAndLocate()
    let before = try #require(try h.storedRecord())
    h.controller.requestRefresh(.retry, origin: .activation)
    #expect(await mainEventually { h.controller.coalescer.inFlight })
    h.controller.lane.cancelCurrent()
    await h.controller.lane.drain()
    let after = try #require(try h.storedRecord())
    #expect(after.confirmedApnsTokenHex == before.confirmedApnsTokenHex)
    #expect(after.confirmedPreferences == before.confirmedPreferences)
    #expect(after.lastRefreshAt == before.lastRefreshAt)
    #expect(after.lastError == before.lastError)
    #expect(after.lastRefreshFailed == before.lastRefreshFailed)
    #expect(after.registeredAt == before.registeredAt)
    #expect(h.controller.machine.phase == .registered)
    #expect(h.controller.coalescer.inFlight == false)
    await h.stop()
  }
}
