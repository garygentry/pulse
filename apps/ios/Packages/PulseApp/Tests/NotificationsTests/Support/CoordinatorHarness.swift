import AppShell
import ConnectionStore
import Foundation
import Monitoring
import NotificationsCore
import Onboarding
import PulseKit
import PulseMock
@testable import Notifications

/// A coordinator built through `NotificationsModule.install` over a `PushMockHarness`'s mock, store and stub platform.
/// The harness's own controller is left unused.
@MainActor
final class CoordinatorHarness {
  let base: PushMockHarness
  let coordinator: NotificationsCoordinator
  let notices: NoticeCenter
  let onboarding: OnboardingCoordinator

  var store: ConnectionStore { base.store }
  var platform: NotificationsPlatform { base.platform }
  var serverID: ServerID { base.serverID }
  var key: PushServerKey { base.key }
  var controller: PushController { coordinator.controller }
  var pairingStore: PairingStore { coordinator.controller.pairingStore }
  var center: StubNotificationCenterClient { platform.center as! StubNotificationCenterClient }

  /// Starts the mock and store, runs `seed` (attachments, defaults), applies `configure` to the platform and then
  /// installs the module.
  static func start(scenarios: [MockOperation: String] = [:],
                    capability: Bool = true,
                    registrar: (any RemoteRegistrar)? = nil,
                    clock: any Clock<Duration> = ContinuousClock(),
                    nickname: String = "pulse-a",
                    extraServers: [String] = [],
                    seed: (PushMockHarness) async throws -> Void = { _ in },
                    configure: (inout NotificationsPlatform) -> Void = { _ in }) async throws -> CoordinatorHarness {
    let base = try await PushMockHarness.start(scenarios: scenarios, capability: capability, registrar: registrar,
                                              clock: clock, nickname: nickname, extraServers: extraServers)
    try await seed(base)
    var platform = base.platform
    configure(&platform)
    return CoordinatorHarness(base: base, platform: platform)
  }

  private init(base: PushMockHarness, platform: NotificationsPlatform) {
    self.base = base
    notices = NoticeCenter()
    let store = base.store
    onboarding = OnboardingCoordinator(store: store, pipeline: AddServerPipeline(store: store, probe: PulseServerProbe(store: store)),
                                       broker: LinkParameterBroker(), makeScanner: { StubCodeScanner(payloads: []) })
    coordinator = NotificationsModule.install(
      store: store, onboarding: onboarding, router: Router(store: store, routes: RouteRegistry()),
      monitoring: MonitoringCoordinator(store: store), notices: notices, otherModalPresented: { false },
      platform: platform)
  }

  /// The mock requests for `operation`.
  func requests(_ operation: ContractOperation) -> [MockRequestRecord] { base.requests(operation) }

  /// Waits for every queued lane job (twice, so a follow-up enqueued by the first finishes too).
  func drain() async {
    await controller.lane.drain()
    await controller.lane.drain()
  }

  func stop() async { await base.stop() }
}

/// Writes `PushDefaults` into the harness's suite before install.
@MainActor
func seedDefaults(_ base: PushMockHarness, _ body: (inout PushDefaults) -> Void) {
  PushDefaultsStore(defaults: base.platform.defaults).update(body)
}
