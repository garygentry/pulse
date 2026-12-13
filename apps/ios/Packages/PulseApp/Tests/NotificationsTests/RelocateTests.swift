import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

/// A credential that cannot be read at start-up (a launch before first unlock) leaves push off; the next activation
/// once the Keychain is readable locates again and adopts the pairing.
@Suite("Relocate", .timeLimit(.minutes(1)))
@MainActor
struct RelocateTests {
  /// Seeds a confirmed pairing, then makes its credential unreadable before install.
  private static func unreadableAtStart(registrar: (any RemoteRegistrar)? = nil, extraServers: [String] = [],
                                        seed: @escaping (PushMockHarness) throws -> Void = { _ in })
    async throws -> CoordinatorHarness {
    try await CoordinatorHarness.start(registrar: registrar, extraServers: extraServers) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID)
      try seed(base)
      base.secure.failReads(endingWith: "push/credential")
    }
  }

  @Test("An unreadable credential at start-up leaves push off and sends nothing")
  func unreadableAtStartStaysOff() async throws {
    let h = try await Self.unreadableAtStart(registrar: SilentRegistrar())
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    await h.drain()
    #expect(h.controller.server == nil)
    #expect(h.coordinator.locateUnreadable == [h.serverID])
    #expect(h.coordinator.status == .off)
    #expect(h.requests(.deviceRegister).isEmpty)
  }

  @Test("The first activation once readable adopts the pairing, registers and publishes the identity")
  func activationAdoptsOnceReadable() async throws {
    let registrar = StubRemoteRegistrar(token: StubPlatform.placeholderToken)
    let h = try await Self.unreadableAtStart(registrar: registrar)
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    #expect(registrar.registerCount == 0)

    h.base.secure.clearReadFailures()
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(h.coordinator.locateUnreadable.isEmpty)
    #expect(h.controller.server?.id == h.serverID)
    #expect(h.controller.machine.server == h.key)
    #expect(registrar.registerCount == 1)
    #expect(h.coordinator.identity.identity?.server == h.serverID)
    #expect(h.coordinator.pushEpochs == [PushEpoch(server: h.key, since: .distantPast)])
    #expect(h.coordinator.status != .off)
  }

  @Test("A relocated pairing whose epoch names another server is deleted and push stays off")
  func relocatedLeftoverRemoved() async throws {
    let since = Date(timeIntervalSince1970: 1_805_000_000)
    let started = Date()
    let h = try await Self.unreadableAtStart(extraServers: ["pulse-b"]) { base in
      let other = PushServerKey(base.server(named: "pulse-b").id)
      seedDefaults(base) { $0.epochs = [PushEpoch(server: other, since: since)] }
    }
    defer { Task { await h.stop() } }
    await h.coordinator.start()

    h.base.secure.clearReadFailures()
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(h.controller.server == nil)
    #expect(h.coordinator.identity.identity == nil)
    #expect(try h.pairingStore.credential(for: h.serverID) == nil)
    #expect(try h.pairingStore.record(for: h.serverID) == nil)
    #expect(await mainWithin { h.requests(.deviceRemove).count == 1 })
    #expect(try await PushLogReader.contains("op=reconcile.leftover", since: started))
  }

  @Test("After a successful relocate, a later activation does not locate again")
  func noLocateAfterAdoption() async throws {
    let h = try await Self.unreadableAtStart(registrar: SilentRegistrar())
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    h.base.secure.clearReadFailures()
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(h.controller.server?.id == h.serverID)

    // A locate now would record the server as unreadable again.
    h.base.secure.failReads(endingWith: "push/credential")
    h.coordinator.sceneBecameActive()
    await h.drain()
    #expect(h.coordinator.locateUnreadable.isEmpty)
    #expect(h.controller.server?.id == h.serverID)
  }
}
