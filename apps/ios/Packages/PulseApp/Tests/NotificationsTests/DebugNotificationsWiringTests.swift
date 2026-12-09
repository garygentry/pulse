#if DEBUG
import Foundation
import NotificationsCore
import PulseKit
import PulseTestSupport
import Testing
import UserNotifications
@testable import Notifications

/// Identity of a seam, outside any macro (the `#expect` expansion of `===` on an existential crashes SILGen).
func isSame(_ seam: Any, _ object: AnyObject) -> Bool {
  (seam as AnyObject) === object
}

@Suite("DebugNotificationsWiring")
@MainActor
struct DebugNotificationsWiringTests {
  private let suiteName = "t.\(UUID())"
  private let clock = TestClock()
  private let liveCenter = StubNotificationCenterClient(permission: .grantedForStub)
  private let liveRegistrar = StubRemoteRegistrar(token: nil)
  private let liveScheduler = StubBackgroundScheduler()
  private let wallDate = Date(timeIntervalSince1970: 1_700_000_000)

  private var live: NotificationsPlatform {
    var info = StubDeviceInfo()
    info.model = "iPhone Test"
    let date = wallDate
    return StubPlatform.make(center: liveCenter, registrar: liveRegistrar, scheduler: liveScheduler,
                             deviceInfo: info, clock: clock, wallClock: { date }, suiteName: suiteName,
                             environment: .production)
  }

  private func cleanUp() { UserDefaults().removePersistentDomain(forName: suiteName) }

  private func expectUnchangedNonStubSeams(_ platform: NotificationsPlatform) {
    #expect(isSame(platform.scheduler, liveScheduler))
    #expect(isSame(platform.clock, clock))
    #expect(platform.deviceInfo.model == "iPhone Test")
    #expect(platform.wallClock() == wallDate)
    #expect(platform.environment == .production)
    #expect(platform.backgroundTaskIdentifier == live.backgroundTaskIdentifier)
    let key = "debug.wiring.\(UUID())"
    platform.defaults().set(true, forKey: key)
    #expect(UserDefaults(suiteName: suiteName)?.bool(forKey: key) == true)
  }

  @Test("All nil keeps every live seam and no start delay")
  func allNilKeepsEveryLiveSeam() {
    defer { cleanUp() }
    let platform = NotificationsPlatform.debugStubbed(apnsToken: nil, permission: nil, grantsWhenAsked: true,
                                                      startDelay: nil, live: live)
    #expect(isSame(platform.center, liveCenter))
    #expect(isSame(platform.registrar, liveRegistrar))
    #expect(platform.debugStartDelay == nil)
    expectUnchangedNonStubSeams(platform)
  }

  @Test("A start delay sets only debugStartDelay")
  func startDelaySetsOnlyDelay() {
    defer { cleanUp() }
    let platform = NotificationsPlatform.debugStubbed(apnsToken: nil, permission: nil, grantsWhenAsked: true,
                                                      startDelay: .milliseconds(2000), live: live)
    #expect(platform.debugStartDelay == .milliseconds(2000))
    #expect(isSame(platform.center, liveCenter))
    #expect(isSame(platform.registrar, liveRegistrar))
    expectUnchangedNonStubSeams(platform)
  }

  @Test("A token installs a registrar that delivers it")
  func tokenInstallsDeliveringRegistrar() async throws {
    defer { cleanUp() }
    let token = StubPlatform.placeholderToken + Data([0x01])
    let platform = NotificationsPlatform.debugStubbed(apnsToken: token, permission: nil, grantsWhenAsked: true,
                                                      startDelay: nil, live: live)
    let registrar = try #require(platform.registrar as? StubRemoteRegistrar)
    #expect(!isSame(registrar, liveRegistrar))
    #expect(registrar.deliveredToken == token)
    #expect(isSame(platform.center, liveCenter))
    let sink = RecordingSink()
    platform.registrar.attach(sink: sink)
    platform.registrar.register()
    #expect(await eventually { !sink.tokens.isEmpty })
    #expect(sink.tokens == [token])
    expectUnchangedNonStubSeams(platform)
  }

  @Test("A permission installs a forwarding center that answers with it")
  func permissionInstallsForwardingCenter() async throws {
    defer { cleanUp() }
    let denied = PermissionSnapshot(authorization: .notDetermined, lockScreen: .notSupported,
                                    notificationCenter: .notSupported, alertStyle: .disabled,
                                    timeSensitive: .notSupported)
    let platform = NotificationsPlatform.debugStubbed(apnsToken: nil, permission: denied, grantsWhenAsked: false,
                                                      startDelay: nil, live: live)
    let center = try #require(platform.center as? StubNotificationCenterClient)
    #expect(!isSame(center, liveCenter))
    #expect(isSame(platform.registrar, liveRegistrar))
    #expect(await platform.center.notificationSettings() == denied)
    #expect(try await platform.center.requestAuthorization([.alert, .sound, .badge]) == false)
    #expect(await platform.center.notificationSettings().authorization == .denied)
    platform.center.setCategories([UNNotificationCategory(identifier: "C", actions: [], intentIdentifiers: [])])
    platform.center.removeAllDelivered()
    try await platform.center.setBadgeCount(4)
    try await platform.center.add(UNNotificationRequest(identifier: "i", content: UNMutableNotificationContent(),
                                                        trigger: nil))
    #expect(liveCenter.calls.categoryIDs == [["C"]])
    #expect(liveCenter.calls.removeAllDelivered == 1)
    #expect(liveCenter.calls.badgeValues == [4])
    #expect(liveCenter.calls.addedIdentifiers == ["i"])
    #expect(liveCenter.calls.authorizationRequests == 0)
    expectUnchangedNonStubSeams(platform)
  }

  @Test("Scheduler, device info, clocks, defaults and environment are unchanged with every input set")
  func schedulerDeviceInfoClockDefaultsEnvironmentUnchanged() {
    defer { cleanUp() }
    let platform = NotificationsPlatform.debugStubbed(
      apnsToken: StubPlatform.placeholderToken, permission: .grantedForStub, grantsWhenAsked: true,
      startDelay: .milliseconds(30000), live: live)
    expectUnchangedNonStubSeams(platform)
  }

  @Test("A start delay holds readiness and the tap buffer until the clock passes it")
  func startDelayHoldsReadiness() async throws {
    let testClock = TestClock()
    let h = try await CoordinatorHarness.start(
      clock: testClock, seed: { try PairingFixtures.seedPairing(store: $0.store, server: $0.serverID) },
      configure: { $0.debugStartDelay = .milliseconds(2000) })
    defer { Task { await h.stop() } }
    let buffer = PendingResponseBuffer(clock: ContinuousClock(), hold: Timing.tapReadinessHold)
    h.coordinator.adopt(buffer)
    var ready = false
    let waiter = Task { @MainActor in
      await h.controller.waitUntilStarted()
      ready = true
    }
    let run = Task { @MainActor in await h.coordinator.start() }
    #expect(await testClock.waitForSleepers(1))
    await testClock.advance(by: .milliseconds(1999))
    for _ in 0..<200 { await Task.yield() }
    #expect(!ready)
    #expect(!buffer.isReady)
    #expect(!h.coordinator.isStarted)
    await testClock.advance(by: .milliseconds(1))
    await run.value
    await waiter.value
    #expect(ready)
    #expect(buffer.isReady)
    #expect(h.controller.server?.id == h.serverID)
  }
}
#endif
