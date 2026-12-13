import AppShell
import ConnectionStore
import Foundation
import Monitoring
import NotificationsCore
import Onboarding
import PulseKit

/// Builds the notifications module for the composition root.
public enum NotificationsModule {
  /// Builds the module, registers the removal participant, attaches the pairing claim and the APNs sink, and arms
  /// capability observation. Performs no network or Keychain I/O and runs no job: it reads the push defaults once and
  /// starts the idle push-lane worker; `start()` does the rest. Call once, after the monitoring module is installed;
  /// then call `start()` from the app's start-up.
  @MainActor
  public static func install(store: ConnectionStore, onboarding: OnboardingCoordinator, router: Router,
                             monitoring: MonitoringCoordinator, notices: NoticeCenter,
                             otherModalPresented: @escaping @MainActor () -> Bool,
                             platform: NotificationsPlatform = .live) -> NotificationsCoordinator {
    let pairingStore = PairingStore(attachments: store.attachments)
    let pushDefaultsStore = PushDefaultsStore(defaults: platform.defaults)
    let identity = DeviceIdentityProvider(pairingStore: pairingStore)
    let background = BackgroundRefresh(scheduler: platform.scheduler, wallClock: platform.wallClock)
    let controller = PushController(store: store, pairingStore: pairingStore, pushDefaultsStore: pushDefaultsStore,
                                    notices: notices, platform: platform, background: background)
    let pairing = PairingFlow(dependencies: PairingDependencies(
      store: store, lane: controller, center: platform.center, registrar: platform.registrar,
      deviceInfo: platform.deviceInfo, clock: platform.clock, otherModalPresented: otherModalPresented))
    let categories = CategoryRegistrar(center: platform.center)
    let tapRouter = TapRouter(router: router, store: store, now: platform.wallClock)
    let badge = BadgeController(
      center: platform.center, alerts: monitoring, store: store,
      pushServer: { [weak identity] in identity?.identity?.server },
      ordering: pushDefaultsStore,
      readAlerts: { [weak store] url in
        guard let store else { return .failure(.cancelled) }
        do throws(PulseError) {
          return .success(try await store.makeClient(for: url).alerts())
        } catch {
          return .failure(error)
        }
      },
      now: platform.wallClock)
    let coordinator = NotificationsCoordinator(
      identity: identity, controller: controller, store: store, pushDefaultsStore: pushDefaultsStore,
      notices: notices, platform: platform, background: background, pairing: pairing, categories: categories,
      tapRouter: tapRouter, badge: badge)
    controller.hooks = .init(
      changed: { [weak coordinator] in coordinator?.refreshIdentity() },
      published: { [weak identity] change in identity?.publish(change) },
      cleanUp: { [weak coordinator] in await coordinator?.performCleanUp() },
      permissionObserved: { [weak coordinator] in coordinator?.notePermission($0) },
      isForeground: { [weak coordinator] in coordinator?.isForeground ?? false },
      postRemovedNotice: { [weak coordinator] in coordinator?.postRemovedNoticeIfPending() })
    platform.registrar.attach(sink: coordinator)
    store.register(removalParticipant: PushRemovalParticipant(controller: controller))
    pairing.attach(to: onboarding.broker)
    coordinator.observeCapabilities()
    return coordinator
  }
}
