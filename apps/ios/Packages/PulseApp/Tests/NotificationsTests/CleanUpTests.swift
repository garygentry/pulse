import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import Synchronization
import Testing
@preconcurrency import UserNotifications
@testable import Notifications

/// Records the order of the delivery calls.
final class OrderRecordingCenter: NotificationCenterClient {
  private let events = Mutex<[String]>([])
  var recorded: [String] { events.withLock { $0 } }

  func requestAuthorization(_ options: UNAuthorizationOptions) async throws -> Bool { true }
  func notificationSettings() async -> PermissionSnapshot { .grantedForStub }
  func setCategories(_ categories: Set<UNNotificationCategory>) { events.withLock { $0.append("categories") } }
  func removeAllDelivered() { events.withLock { $0.append("removeAllDelivered") } }
  func setBadgeCount(_ count: Int) async throws { events.withLock { $0.append("badge=\(count)") } }
  #if DEBUG
  func add(_ request: UNNotificationRequest) async throws { events.withLock { $0.append("add") } }
  #endif
}

@Suite("CleanUp", .timeLimit(.minutes(1)))
@MainActor
struct CleanUpTests {
  static let pushA = PushAttribution.pushServer(TapFixtures.key(TapFixtures.aID))

  @Test("Clean-up removes every delivered notification, then writes badge 0, and relabels an open handoff sheet")
  func cleanUpOrderAndRelabel() async {
    let pairing = await PairingHarness()
    let (tap, router, _) = TapFixtures.make()
    let center = OrderRecordingCenter()
    let suiteName = "t.\(UUID())"
    defer { UserDefaults().removePersistentDomain(forName: suiteName) }
    let coordinator = CoordinatorParts.make(store: pairing.store, pairing: pairing.flow, tapRouter: tap,
                                            center: center, suiteName: suiteName)
    tap.handle(TapFixtures.alert(), attribution: Self.pushA)
    let before = tap.payload
    #expect(before?.handoffServerName != nil)
    #expect(before?.label != .serverNoLongerConnected)

    await coordinator.performCleanUp()

    #expect(center.recorded == ["removeAllDelivered", "badge=0"])
    #expect(tap.payload?.label == .serverNoLongerConnected)
    #expect(tap.payload?.handoffServerName == nil)
    #expect(tap.payload?.snapshot == before?.snapshot)
    #expect(router.calls.isEmpty)
  }

  @Test("Clean-up with no sheet open only removes and clears")
  func cleanUpWithoutSheet() async {
    let pairing = await PairingHarness()
    let (tap, _, _) = TapFixtures.make()
    let center = OrderRecordingCenter()
    let suiteName = "t.\(UUID())"
    defer { UserDefaults().removePersistentDomain(forName: suiteName) }
    let coordinator = CoordinatorParts.make(store: pairing.store, pairing: pairing.flow, tapRouter: tap,
                                            center: center, suiteName: suiteName)
    await coordinator.performCleanUp()
    #expect(center.recorded == ["removeAllDelivered", "badge=0"])
    #expect(tap.payload == nil)
  }
}
