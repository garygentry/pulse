import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
@testable import Notifications

/// A coordinator built directly from test collaborators: a given store, pairing flow, tap router and center. No
/// start-up runs; the caller drives the members under test.
@MainActor
enum CoordinatorParts {
  static func make(store: ConnectionStore, pairing: PairingFlow, tapRouter: TapRouter,
                   center: any NotificationCenterClient = StubNotificationCenterClient(permission: .grantedForStub),
                   suiteName: String, environment: PushEnvironment = .sandbox) -> NotificationsCoordinator {
    let platform = StubPlatform.make(suiteName: suiteName, environment: environment)
    var withCenter = platform
    withCenter.center = center
    let pairingStore = PairingStore(attachments: store.attachments)
    let pushDefaultsStore = PushDefaultsStore(defaults: withCenter.defaults)
    let background = BackgroundRefresh(scheduler: withCenter.scheduler, wallClock: withCenter.wallClock)
    let controller = PushController(store: store, pairingStore: pairingStore, pushDefaultsStore: pushDefaultsStore,
                                    notices: NoticeCenter(), platform: withCenter, background: background)
    let badge = BadgeController(center: center, alerts: FakeAlertsSource(), store: FakeStoreView(),
                                pushServer: { nil }, ordering: FakeOrdering(),
                                readAlerts: { _ in .failure(.cancelled) }, now: { TapFixtures.tapTime })
    return NotificationsCoordinator(
      identity: DeviceIdentityProvider(pairingStore: pairingStore), controller: controller, store: store,
      pushDefaultsStore: pushDefaultsStore, notices: NoticeCenter(), platform: withCenter, background: background,
      pairing: pairing, categories: CategoryRegistrar(center: center), tapRouter: tapRouter, badge: badge)
  }
}
