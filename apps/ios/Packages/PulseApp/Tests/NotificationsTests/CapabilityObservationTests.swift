import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

@Suite("CapabilityObservation", .timeLimit(.minutes(1)))
@MainActor
struct CapabilityObservationTests {
  typealias Sample = NotificationsCoordinator.CapabilitySample

  /// A started coordinator over a seeded pairing, after the store's own handshake with the push-capable mock landed
  /// (so later store changes cannot race the hand-built samples).
  private func started(_ edit: @escaping (inout PairingRecord) -> Void = { _ in }) async throws
    -> (CoordinatorHarness, Date) {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in try seedRecord(base, edit) }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    #expect(await mainWithin { h.store.servers.first?.lastHandshake != nil })
    let handshakeAt = try #require(h.store.servers.first?.lastHandshake?.at)
    await h.coordinator.start()
    await h.drain()
    return (h, handshakeAt)
  }

  private func puts(_ h: CoordinatorHarness) -> Int { h.requests(.deviceRegister).count }

  @Test("Evidence comes only from session-outcome handshakes; an unreachable one does not suspend")
  func unreachableHandshakeDoesNotSuspend() async throws {
    // sampleCapabilities over chosen handshakes.
    let at = Date(timeIntervalSince1970: 1_795_000_000)
    let ids = (0..<5).map { _ in ServerID(raw: UUID()) }
    func record(_ outcome: HandshakeRecord.Outcome, push: Bool) -> HandshakeRecord {
      HandshakeRecord(outcome: .known(outcome), contract: nil, capabilities: push ? [KnownCapability.push] : [], at: at)
    }
    let rows: [(ServerID, HandshakeRecord?)] = [(ids[0], record(.compatible, push: true)), (ids[1], record(.serverTooOld, push: false)),
                   (ids[2], record(.clientTooOld, push: true)), (ids[3], record(.unreachable, push: false)),
                   (ids[4], nil)]
    let servers = rows.enumerated().map { index, item in
      SavedServer(id: item.0, baseURL: URL(string: "https://pulse-\(index).example.com")!, nickname: "pulse-\(index)",
                  lastHandshake: item.1)
    }
    let samples = NotificationsCoordinator.capabilitySamples(of: servers)
    #expect(samples.map(\.hasPush) == [true, false, true, nil, nil])
    #expect(samples.map(\.handshakeAt) == [at, at, at, at, nil])

    // An unreachable handshake on the push server: no evidence, so nothing changes.
    let (h, handshakeAt) = try await started()
    defer { Task { await h.stop() } }
    #expect(h.coordinator.hasPushCapability(h.serverID))
    h.coordinator.applyCapabilitySample([Sample(id: h.serverID, hasPush: nil,
                                                handshakeAt: handshakeAt.addingTimeInterval(10))])
    await h.drain()
    #expect(h.controller.machine.phase == .registered)
    #expect(h.coordinator.pairingRecord?.capabilitySuspended == false)
    #expect(h.coordinator.hasPushCapability(h.serverID))
  }

  @Test("A session handshake without push suspends: credential kept, nothing unregistered")
  func lostCapabilitySuspends() async throws {
    let (h, handshakeAt) = try await started()
    defer { Task { await h.stop() } }
    h.coordinator.applyCapabilitySample([Sample(id: h.serverID, hasPush: false,
                                                handshakeAt: handshakeAt.addingTimeInterval(10))])
    await h.drain()
    #expect(h.controller.machine.phase == .suspended)
    #expect(h.coordinator.pairingRecord?.capabilitySuspended == true)
    #expect(!h.coordinator.hasPushCapability(h.serverID))
    #expect(try h.pairingStore.credential(for: h.serverID) != nil)
    #expect(h.requests(.deviceRemove).isEmpty)
    #expect(puts(h) == 0)
    #expect(h.coordinator.status == .unavailableOnServer)
  }

  @Test("Push back with a newer handshake gives exactly one PUT")
  func newerHandshakeGivesExactlyOnePUT() async throws {
    let (h, handshakeAt) = try await started()
    defer { Task { await h.stop() } }
    let lostAt = handshakeAt.addingTimeInterval(10)
    h.coordinator.applyCapabilitySample([Sample(id: h.serverID, hasPush: false, handshakeAt: lostAt)])
    await h.drain()
    #expect(h.controller.machine.phase == .suspended)
    // Same handshake: not a new signal.
    h.coordinator.applyCapabilitySample([Sample(id: h.serverID, hasPush: true, handshakeAt: lostAt)])
    await h.drain()
    #expect(puts(h) == 0)
    // A newer handshake that shows push.
    let backAt = handshakeAt.addingTimeInterval(20)
    h.coordinator.applyCapabilitySample([Sample(id: h.serverID, hasPush: true, handshakeAt: backAt)])
    h.coordinator.applyCapabilitySample([Sample(id: h.serverID, hasPush: true, handshakeAt: backAt)])
    await h.drain()
    #expect(await mainWithin { puts(h) == 1 })
    await h.drain()
    #expect(puts(h) == 1)
    #expect(h.requests(.pairingRedeem).isEmpty)
    #expect(h.controller.machine.phase == .registered)
    #expect(h.coordinator.pairingRecord?.capabilitySuspended == false)
  }

  @Test("After a 405 the old handshake still lists push, but makes no PUT")
  func staleRecordAfter405MakesNoPUT() async throws {
    let (h, _) = try await started { $0.capabilitySuspended = true }
    defer { Task { await h.stop() } }
    #expect(h.controller.machine.phase == .suspended)
    h.coordinator.applyCapabilitySample(h.coordinator.sampleCapabilities())
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(puts(h) == 0)
    #expect(h.controller.machine.phase == .suspended)
  }

  @Test("A push server that vanishes without removal ends push locally, with no network")
  func vanishedServerEndsPush() async throws {
    let (h, _) = try await started()
    defer { Task { await h.stop() } }
    let id = h.serverID   // read before the reset empties the list
    var changes: [DeviceIdentityChange] = []
    let stream = h.coordinator.identity.changes()
    let reader = Task { @MainActor in
      for await change in stream {
        changes.append(change)
        if case .serverRemoved = change { break }
      }
    }
    try await h.store.debugResetAll()
    #expect(await mainWithin { h.controller.server == nil })
    await h.drain()
    _ = await reader.value
    #expect(changes.contains(.serverRemoved(id)))
    #expect(h.controller.machine.phase == .off)
    #expect(h.requests(.deviceRemove).isEmpty)
    #expect(h.coordinator.pushCapability.isEmpty)
  }

  @Test("A non-push server only updates the capability map")
  func nonPushServerOnlyUpdatesMap() async throws {
    let (h, handshakeAt) = try await started()
    defer { Task { await h.stop() } }
    let other = ServerID(raw: UUID())
    let own = Sample(id: h.serverID, hasPush: true, handshakeAt: handshakeAt)
    h.coordinator.applyCapabilitySample([own, Sample(id: other, hasPush: false, handshakeAt: handshakeAt)])
    #expect(h.coordinator.pushCapability[other] == false)
    h.coordinator.applyCapabilitySample([own, Sample(id: other, hasPush: true,
                                                     handshakeAt: handshakeAt.addingTimeInterval(10))])
    #expect(h.coordinator.hasPushCapability(other))
    // No evidence keeps the last value.
    h.coordinator.applyCapabilitySample([own, Sample(id: other, hasPush: nil, handshakeAt: nil)])
    #expect(h.coordinator.hasPushCapability(other))
    await h.drain()
    #expect(puts(h) == 0)
    #expect(h.controller.machine.phase == .registered)
  }
}
