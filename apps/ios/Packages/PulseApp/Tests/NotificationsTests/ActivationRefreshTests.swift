import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

/// Writes the placeholder pairing for the harness's server, edited by `edit`, through `PairingStore`.
@MainActor
func seedRecord(_ base: PushMockHarness, _ edit: (inout PairingRecord) -> Void = { _ in }) throws {
  var record = try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
  edit(&record)
  try PairingStore(attachments: base.store.attachments).update(record, for: base.serverID)
}

@Suite("ActivationRefresh", .timeLimit(.minutes(1)))
@MainActor
struct ActivationRefreshTests {
  /// A harness seeded with `edit`, started, with the placeholder token in memory.
  private func started(_ edit: @escaping (inout PairingRecord) -> Void = { _ in }) async throws -> CoordinatorHarness {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in try seedRecord(base, edit) }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    await h.coordinator.start()
    await h.drain()
    return h
  }

  private func puts(_ h: CoordinatorHarness) -> Int { h.requests(.deviceRegister).count }

  @Test("An activation requests at most one PUT, and a fresh registration none")
  func atMostOnePUTPerActivation() async throws {
    let h = try await started()   // registered long before the harness's wall clock: stale
    defer { Task { await h.stop() } }
    #expect(puts(h) == 0)
    h.coordinator.sceneBecameActive()
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(await mainWithin { puts(h) == 1 })
    #expect(h.coordinator.pairingRecord?.lastRefreshAt == PushMockHarness.now)
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(puts(h) == 1)
  }

  @Test("An activation is skipped while a refresh is queued or in flight")
  func skippedWhileInFlightOrQueued() async throws {
    let h = try await started { $0.lastRefreshAt = PushMockHarness.now.addingTimeInterval(-25 * 3600) }
    defer { Task { await h.stop() } }
    // Queued.
    h.controller.requestRefresh(.preferencesChanged, origin: .demand)
    #expect(h.controller.coalescer.queued)
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(puts(h) == 1)
    // In flight: a new token gives the activation a reason, but the PUT already in flight absorbs nothing.
    h.controller.requestRefresh(.preferencesChanged, origin: .demand)
    #expect(await mainEventually { h.controller.coalescer.inFlight })
    let other = Data(repeating: 1, count: 32)
    h.controller.setAPNsToken(other, hex: PushController.hex(other))
    #expect(h.coordinator.activationRefreshReason() == .tokenChanged)
    h.coordinator.sceneBecameActive()
    #expect(!h.controller.coalescer.queued)
    #expect(h.controller.coalescer.followUpReason == nil)
    await h.drain()
    #expect(puts(h) == 2)
  }

  @Test("An unknown environment refreshes once at the next activation")
  func unknownEnvironmentRefreshesOnceAtNextActivation() async throws {
    let h = try await started {
      $0.needsRefresh = true
      $0.lastRefreshAt = PushMockHarness.now
    }
    defer { Task { await h.stop() } }
    #expect(h.coordinator.activationRefreshReason() == .environmentUnknown)
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(puts(h) == 1)
    #expect(h.coordinator.pairingRecord?.needsRefresh == false)
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(puts(h) == 1)
  }

  @Test("A suspended pairing never retries at activation")
  func suspendedNoRetry() async throws {
    let h = try await started {
      $0.capabilitySuspended = true
      $0.lastRefreshFailed = true
      $0.lastError = RegistrationErrorSummary(code: .serverError, at: PushMockHarness.now)
    }
    defer { Task { await h.stop() } }
    #expect(h.coordinator.activationRefreshReason() == nil)
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(puts(h) == 0)
  }

  @Test("A transient failure retries at the next activation")
  func transientRetriesAtActivation() async throws {
    let h = try await started {
      $0.lastRefreshFailed = true
      $0.lastError = RegistrationErrorSummary(code: .unreachable, at: PushMockHarness.now)
      $0.lastRefreshAt = PushMockHarness.now
    }
    defer { Task { await h.stop() } }
    #expect(h.coordinator.activationRefreshReason() == .retry)
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(puts(h) == 1)
    #expect(h.coordinator.pairingRecord?.lastError == nil)
    #expect(h.coordinator.pairingRecord?.lastRefreshFailed == false)
  }

  @Test("A registration older than 24 h refreshes; a younger one does not")
  func staleAfter24hRefreshes() async throws {
    let fresh = try await started { $0.lastRefreshAt = PushMockHarness.now.addingTimeInterval(-23 * 3600) }
    #expect(fresh.coordinator.activationRefreshReason() == nil)
    fresh.coordinator.sceneBecameActive()
    await fresh.drain()
    #expect(puts(fresh) == 0)
    await fresh.stop()

    let stale = try await started { $0.lastRefreshAt = PushMockHarness.now.addingTimeInterval(-24 * 3600 - 1) }
    defer { Task { await stale.stop() } }
    #expect(stale.coordinator.activationRefreshReason() == .activation)
    stale.coordinator.sceneBecameActive()
    await stale.drain()
    #expect(puts(stale) == 1)
  }

  @Test("Every activation reads the permission again")
  func permissionReadEveryActivation() async throws {
    let h = try await started { $0.lastRefreshAt = PushMockHarness.now }
    defer { Task { await h.stop() } }
    #expect(h.coordinator.permission == .grantedForStub)
    var denied = PermissionSnapshot.grantedForStub
    denied.authorization = .denied
    h.center.setPermission(denied)
    h.coordinator.sceneBecameActive()
    #expect(await mainEventually { h.coordinator.permission?.authorization == .denied })
    #expect(h.coordinator.status == .needsPermission)
    h.center.setPermission(.grantedForStub)
    h.coordinator.sceneBecameActive()
    #expect(await mainEventually { h.coordinator.permission?.authorization == .authorized })
    #expect(h.coordinator.status == .on)
  }
}
