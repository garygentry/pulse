import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import Testing
@testable import Notifications

@MainActor
@Suite("PushServerMarker", .serialized)
struct PushServerMarkerTests {
  @Test("The marker shows only for the push server, and never while push is off")
  func markerOnlyForPushServer() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar(), extraServers: ["pulse-b"]) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID, at: PushMockHarness.now)
    }
    defer { Task { await h.stop() } }
    let other = h.base.server(named: "pulse-b").id
    let accessory = PushServerMarker.accessory(for: h.coordinator)

    // Before start() nothing is located: push is off.
    #expect(h.coordinator.pushServerID == nil)
    #expect(accessory(h.serverID) == nil)
    #expect(h.coordinator.pushServerMarker(for: h.serverID) == nil)

    await h.coordinator.start()
    await h.drain()
    #expect(h.coordinator.pushServerID == h.serverID)
    #expect(accessory(h.serverID) != nil)
    #expect(h.coordinator.pushServerMarker(for: h.serverID) != nil)
    #expect(accessory(other) == nil)
    #expect(h.coordinator.pushServerMarker(for: other) == nil)
  }

  @Test("With no pairing at all the marker never shows")
  func markerNilWithoutPairing() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar())
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    await h.drain()
    #expect(h.coordinator.pushServerID == nil)
    #expect(h.coordinator.pushServerMarker(for: h.serverID) == nil)
  }

  @Test("The contributions carry the notifications id and order 100")
  func contributionsShape() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar())
    defer { Task { await h.stop() } }
    #expect(h.coordinator.settingsContribution.id == "notifications")
    #expect(h.coordinator.settingsContribution.order == 100)
    #expect(h.coordinator.diagnosticsContribution.id == "notifications")
    #expect(h.coordinator.diagnosticsContribution.order == 100)
  }
}
