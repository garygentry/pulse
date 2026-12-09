#if DEBUG
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

@Suite("DebugSeed", .timeLimit(.minutes(1)))
@MainActor
struct DebugSeedTests {
  /// The permission a `needsPermission` seed runs with.
  static let denied = PermissionSnapshot(
    authorization: .denied, lockScreen: .disabled, notificationCenter: .disabled, alertStyle: .disabled,
    timeSensitive: .disabled)

  @Test("apply seeds the status it names, with that key's companion stubs", arguments: NotificationsDebugSeed.knownKeys.sorted())
  func seededStatus(key: String) async throws {
    var scenarios: [MockOperation: String] = [:]
    var registrar: any RemoteRegistrar = StubRemoteRegistrar(token: StubPlatform.placeholderToken)
    var capability = true
    switch key {
    case "settingUp", "preferencesPendingSync": scenarios[.deviceRegister] = "timeout"
    case "refreshOverdue": scenarios[.deviceRegister] = "push-unavailable"
    case "registrationFailed": registrar = StubRemoteRegistrar(token: nil)
    case "unavailableOnServer": capability = false
    default: break
    }
    var applied = false
    let h = try await CoordinatorHarness.start(
      scenarios: scenarios, capability: capability, registrar: registrar,
      seed: { base in
        applied = await NotificationsDebugSeed.apply(key: key, store: base.store, platform: base.platform,
                                                    now: PushMockHarness.now)
      },
      configure: { platform in
        if key == "needsPermission" {
          platform.center = StubNotificationCenterClient(permission: Self.denied, grantsWhenAsked: false)
        }
      })
    defer { Task { await h.stop() } }
    #expect(applied)
    await h.coordinator.start()
    if key == "settingUp" {
      // A fresh pairing reads `settingUp` only while its first registration is in flight (the PUT is held).
      #expect(await mainWithin { h.controller.coalescer.inFlight })
    }
    #expect(h.coordinator.status.identifierKey == key)
    if key == "refreshOverdue" {
      #expect(h.coordinator.status
        == .refreshOverdue(lastSuccess: PushMockHarness.now.addingTimeInterval(-NotificationsDebugSeed.overdueAge)))
    }
  }

  @Test("An unknown key returns false and writes nothing")
  func unknownKeyWritesNothing() async throws {
    let h = try await PushMockHarness.start()
    defer { Task { await h.stop() } }
    let suite = try #require(UserDefaults(suiteName: h.suiteName))
    defer { suite.removePersistentDomain(forName: h.suiteName) }
    let pairingStore = PairingStore(attachments: h.store.attachments)
    let applied = await NotificationsDebugSeed.apply(key: "bogus", store: h.store, platform: h.platform,
                                                     now: PushMockHarness.now)
    #expect(!applied)
    #expect(try pairingStore.credential(for: h.serverID) == nil)
    #expect(try pairingStore.record(for: h.serverID) == nil)
    #expect(suite.data(forKey: PushDefaults.key) == nil)
    #expect(h.secure.writeCount(endingWith: "push/credential") == 0)
    #expect(h.secure.writeCount(endingWith: "push/pairing") == 0)
  }

  @Test("With no saved server, apply returns true and writes nothing")
  func noSavedServerWritesNothing() async throws {
    let store = ConnectionStore.inMemory()
    await store.start()
    #expect(store.servers.isEmpty)
    let suiteName = "test.seed.\(UUID().uuidString)"
    let suite = try #require(UserDefaults(suiteName: suiteName))
    defer { suite.removePersistentDomain(forName: suiteName) }
    let platform = StubPlatform.make(suiteName: suiteName)
    let applied = await NotificationsDebugSeed.apply(key: "on", store: store, platform: platform,
                                                     now: PushMockHarness.now)
    #expect(applied)
    #expect(suite.data(forKey: PushDefaults.key) == nil)
  }
}
#endif
