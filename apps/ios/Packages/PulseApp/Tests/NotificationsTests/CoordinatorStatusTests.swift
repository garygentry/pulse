import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import Testing
@testable import Notifications

@Suite("CoordinatorStatus", .timeLimit(.minutes(1)))
@MainActor
struct CoordinatorStatusTests {
  typealias H = PairingHarness
  static let pushA = PushAttribution.pushServer(TapFixtures.key(TapFixtures.aID))

  /// A pairing harness and a tap router wired into one directly built coordinator.
  @MainActor
  private struct Rig {
    let pairing: PairingHarness
    let tap: TapRouter
    let router: FakeRouter
    let tapStore: FakeStoreView
    let coordinator: NotificationsCoordinator
    let suiteName: String

    var declinedLines: [String] { pairing.outcomeLines.filter { $0.hasSuffix("outcome=declined") } }
  }

  private func rig(environment: PushEnvironment = .sandbox) async -> Rig {
    let pairing = await H(center: RecordingCenter(permission: snapshot(.notDetermined)))
    let (tap, router, tapStore) = TapFixtures.make()
    let suiteName = "t.\(UUID())"
    let coordinator = CoordinatorParts.make(store: pairing.store, pairing: pairing.flow, tapRouter: tap,
                                            suiteName: suiteName, environment: environment)
    return Rig(pairing: pairing, tap: tap, router: router, tapStore: tapStore, coordinator: coordinator,
               suiteName: suiteName)
  }

  private func cleanUp(_ rig: Rig) { UserDefaults().removePersistentDomain(forName: rig.suiteName) }

  @Test("turnedOff is published only after the credential and identity are gone")
  func identityPublishedAfterDelete() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID, at: PushMockHarness.now)
    }
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    #expect(h.coordinator.identity.identity?.server == h.serverID)
    let stream = h.coordinator.identity.changes()
    let id = h.serverID
    let watcher = Task { @MainActor () -> (credentialGone: Bool, identityGone: Bool)? in
      for await change in stream where change == .turnedOff(id) {
        let gone = (try? h.pairingStore.credential(for: id)) == nil
        return (gone, h.coordinator.identity.credential(for: id) == nil)
      }
      return nil
    }
    h.controller.perform(.turnOff)
    let seen = try #require(await watcher.value)
    #expect(seen.credentialGone)
    #expect(seen.identityGone)
    #expect(h.coordinator.identity.identity == nil)
    #expect(h.coordinator.status == .off)
  }

  @Test("Desired preferences that differ from the confirmed set resolve to preferencesPendingSync (P-10)")
  func preferencesPendingP10() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID, at: PushMockHarness.now)
    }
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    #expect(h.coordinator.status == .on)
    var record = try #require(h.controller.record)
    record.preferences.info.toggle()
    try h.pairingStore.update(record, for: h.serverID)
    h.controller.syncServerMirror()
    h.coordinator.refreshIdentity()
    #expect(h.coordinator.status == .preferencesPendingSync)
    #expect(h.coordinator.identity.identity?.status == .preferencesPendingSync)
    #expect(h.coordinator.settingsIndicator == nil)
  }

  @Test("The Settings indicator is attention exactly while the status is a problem")
  func settingsIndicatorOnProblem() async throws {
    let healthy = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID, at: PushMockHarness.now)
    }
    defer { Task { await healthy.stop() } }
    await healthy.coordinator.start()
    #expect(healthy.coordinator.status == .on)
    #expect(healthy.coordinator.settingsIndicator == nil)

    let removed = try await CoordinatorHarness.start { base in
      seedDefaults(base) { $0.pendingRemovedNotice = RemovedNotice(nickname: "pulse-a", at: PushMockHarness.now) }
    }
    defer { Task { await removed.stop() } }
    await removed.coordinator.start()
    #expect(removed.coordinator.status == .removedByServer)
    #expect(removed.coordinator.settingsIndicator == .attention(NotificationsStrings.indicatorAttention))
    removed.coordinator.acknowledgeRemovedNotice()
    #expect(removed.coordinator.status == .off)
    #expect(removed.coordinator.settingsIndicator == nil)
  }

  @Test("A token delivered before start() is compared with the confirmed one only after start-up")
  func tokenFromCallbackComparedAfterStart() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID, at: PushMockHarness.now)
    }
    defer { Task { await h.stop() } }
    let other = Data(repeating: 0x11, count: 32)
    h.coordinator.didReceiveAPNsToken(other)
    await h.drain()
    #expect(h.requests(.deviceRegister).isEmpty)
    await h.coordinator.start()
    await h.drain()
    #expect(await mainWithin { h.requests(.deviceRegister).count == 1 })
    await h.drain()
    #expect(h.requests(.deviceRegister).count == 1)
  }

  @Test("A token equal to the confirmed one requests nothing")
  func confirmedTokenNoRefresh() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID, at: PushMockHarness.now)
    }
    defer { Task { await h.stop() } }
    await h.coordinator.start()
    h.coordinator.didReceiveAPNsToken(StubPlatform.placeholderToken)
    await h.drain()
    #expect(h.requests(.deviceRegister).isEmpty)
  }

  @Test("sheetDismissed with nothing presented changes nothing")
  func sheetDismissedNoOpWhenNothingPresented() async {
    let r = await rig()
    defer { cleanUp(r) }
    #expect(r.coordinator.presentedSheet == nil)
    r.coordinator.sheetDismissed()
    #expect(r.coordinator.presentedSheet == nil)
    #expect(r.pairing.outcomeLines.isEmpty)
    #expect(r.router.calls.isEmpty)
  }

  @Test("sheetDismissed after code cleared the pairing sheet declines nothing; same for a cleared payload sheet")
  func sheetDismissedAfterCodeClearIsNoOp() async {
    let r = await rig()
    defer { cleanUp(r) }
    r.pairing.receive(H.a)
    #expect(await r.pairing.awaitConfirmation() != nil)
    guard case .pairing? = r.coordinator.presentedSheet else {
      Issue.record("pairing sheet not presented")
      return
    }
    r.coordinator.yieldPairing {}
    #expect(r.coordinator.presentedSheet == nil)
    await r.pairing.drive(budget: .seconds(1)) { r.pairing.flow.currentStep == nil }
    let outcomes = r.pairing.outcomeLines
    #expect(outcomes.count == 1)
    #expect(outcomes.first?.hasSuffix("outcome=superseded") == true)
    r.coordinator.sheetDismissed()
    await r.pairing.drive(budget: .seconds(1))
    #expect(r.pairing.outcomeLines == outcomes)
    #expect(r.declinedLines.isEmpty)

    // The payload sheet, cleared by a live handoff.
    r.tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    guard case .payload? = r.coordinator.presentedSheet else {
      Issue.record("payload sheet not presented")
      return
    }
    r.tapStore.state = .live(lastHeard: TapFixtures.tapTime)
    #expect(await mainEventually { r.tap.payload == nil })
    let calls = r.router.calls
    #expect(calls.count == 1)
    r.coordinator.sheetDismissed()
    await drainMainActor()
    #expect(r.router.calls == calls)
    #expect(r.coordinator.presentedSheet == nil)
  }

  @Test("sheetDismissed twice declines once")
  func sheetDismissedTwiceIsIdempotent() async {
    let r = await rig()
    defer { cleanUp(r) }
    r.pairing.receive(H.a)
    #expect(await r.pairing.awaitConfirmation() != nil)
    r.coordinator.sheetDismissed()
    r.coordinator.sheetDismissed()
    await r.pairing.drive(budget: .seconds(1)) { r.pairing.flow.currentStep == nil }
    r.coordinator.sheetDismissed()
    await r.pairing.drive(budget: .seconds(1))
    #expect(r.declinedLines.count == 1)
    #expect(r.pairing.outcomeLines.count == 1)
    #expect(r.coordinator.presentedSheet == nil)

    r.tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    #expect(r.tap.payload != nil)
    r.coordinator.sheetDismissed()
    r.coordinator.sheetDismissed()
    #expect(r.tap.payload == nil)
    #expect(r.router.calls.isEmpty)
  }

  @Test("buildEnvironment is the platform's APNs environment")
  func buildEnvironmentMatchesPlatform() async {
    for environment in [PushEnvironment.sandbox, .production] {
      let r = await rig(environment: environment)
      #expect(r.coordinator.buildEnvironment == environment)
      #expect(r.coordinator.buildEnvironment == r.coordinator.platform.environment)
      cleanUp(r)
    }
  }
}
