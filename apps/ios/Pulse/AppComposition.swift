import SwiftUI
import OSLog
import PulseKit
import ConnectionStore
import AppShell
import Onboarding
import Settings
import Monitoring
import Notifications
import NotificationsCore
#if DEBUG
import DebugSupport
#endif

/// The app's object graph. Built once per process (single scene) and owned by `PulseApp`.
///
/// Concurrency: `@MainActor`. Every member is main-actor state or a main-actor object.
@MainActor @Observable
final class AppEnvironment {
  /// The saved servers and the active server's connection state.
  let store: ConnectionStore
  /// Feature routes, keyed by path. Built-ins `home` and `settings` are registered by its init.
  let routes: RouteRegistry
  /// Section roots.
  let sections: SectionRegistry
  /// The deep-link router.
  let router: Router
  /// Onboarding's app-wide owner: the add pipeline, the link-parameter broker, the scanner factory and the
  /// presenter for external connect links. Later features call `onboarding.broker.claim(_:handler:)` here.
  let onboarding: OnboardingCoordinator
  /// Monitoring's coordinator: the one session for the active server. Injected with `.environment`.
  let monitoring: MonitoringCoordinator
  /// App-wide notices shown above every screen. Injected with `.environment`.
  let notices: NoticeCenter
  /// Notifications' coordinator: push registration, pairing, delivery, taps and the badge. Injected with
  /// `.environment`.
  let notifications: NotificationsCoordinator

  /// Drives the add-server sheet opened from the server switcher or Settings.
  var isAddFlowPresented = false

  #if DEBUG
  /// The parsed debug launch arguments; read once by `start()`.
  @ObservationIgnored private var debug = DebugLaunchArguments.parse([])
  #endif

  private init(store: ConnectionStore, routes: RouteRegistry, sections: SectionRegistry,
               router: Router, onboarding: OnboardingCoordinator, monitoring: MonitoringCoordinator,
               notices: NoticeCenter, notifications: NotificationsCoordinator) {
    self.store = store
    self.routes = routes
    self.sections = sections
    self.router = router
    self.onboarding = onboarding
    self.monitoring = monitoring
    self.notices = notices
    self.notifications = notifications
  }

  /// Builds and wires the graph. Never performs I/O; `start()` does.
  static func make(arguments: [String] = ProcessInfo.processInfo.arguments) -> AppEnvironment {
    // 1. Transport and store. Debug builds may admit the loopback mock named on the command line;
    //    Release is always .httpsOnly.
    #if DEBUG
    let debug = DebugLaunchArguments.parse(arguments)
    let transport = debug.transportPolicy
    #else
    let transport = TransportPolicy.httpsOnly
    #endif
    let store = ConnectionStore(transport: transport)

    // 2. Onboarding. The probe builds its client with the store, so it shares the store's transport policy.
    let pipeline = AddServerPipeline(store: store, probe: PulseServerProbe(store: store))
    let broker = LinkParameterBroker()
    #if DEBUG
    let makeScanner: @MainActor () -> any CodeScanner
    if debug.stubScannerPayloads.isEmpty {
      makeScanner = { AVCodeScanner() }
    } else {
      let payloads = debug.stubScannerPayloads
      let permission = debug.stubCameraPermission.flatMap(CameraPermission.init(rawValue:)) ?? .authorized
      makeScanner = { StubCodeScanner(payloads: payloads, permission: permission) }
    }
    #else
    let makeScanner: @MainActor () -> any CodeScanner = { AVCodeScanner() }
    #endif
    let onboarding = OnboardingCoordinator(store: store, pipeline: pipeline, broker: broker,
                                           makeScanner: makeScanner)

    // 3. Registries and router. RouteRegistry.init registers `home` and `settings`.
    let routes = RouteRegistry()
    let sections = SectionRegistry()
    let router = Router(store: store, routes: routes)
    // Registers overview, alerts (with its badge), estate and timeline, the five monitoring routes and the
    // preferences removal participant.
    #if DEBUG
    // A reset launch also starts from a fresh install's Overview layout, which is app-wide rather than per server.
    if debug.resetState { UserDefaults.standard.removeObject(forKey: ViewPreferences.overviewKey) }
    let monitoring = MonitoringModule.install(store: store, sections: sections, routes: routes, router: router,
                                              debugTimelinePausedOffset: debug.timelinePausedOffset)
    #else
    let monitoring = MonitoringModule.install(store: store, sections: sections, routes: routes, router: router)
    #endif

    // 3b. Notifications. Its modal check reads the environment through a weak reference, filled once `env` exists;
    //     nothing reads it before `make` returns.
    let notices = NoticeCenter()
    let envRef = AppEnvironmentRef()
    // Debug platform hook: a later change swaps `.live` for the platform built from the debug launch arguments.
    let notifications = NotificationsModule.install(
      store: store, onboarding: onboarding, router: router, monitoring: monitoring, notices: notices,
      otherModalPresented: { [envRef, onboarding] in
        (envRef.value?.isAddFlowPresented ?? false) || onboarding.isPresentingConfirmation
      },
      platform: .live)
    // The app delegate may already hold an APNs token, a tap or a background task; hand them over now.
    NotificationsEntryPoint.shared.fill(notifications)

    sections.register(.settings, indicator: { [notifications] in notifications.settingsIndicator }) {
      SettingsRoot(contributions: [notifications.settingsContribution],
                   diagnostics: [notifications.diagnosticsContribution],
                   rowAccessory: { [notifications] id in notifications.pushServerMarker(for: id) })
    }
    // Later features register their routes and claim connect-link parameters here.

    // 4. Router hooks. AppShell cannot import Onboarding, so both hooks are closures.
    // A connect link first takes down an open pairing sheet, then opens onboarding's confirmation.
    router.connectLinkHandler = { [onboarding, notifications] link, origin in
      notifications.yieldPairing { onboarding.presentConnectLink(link, origin: origin) }
    }
    router.linkRejectionMessage = { rejection in
      let message = RejectionMessages.message(for: rejection, context: .external)
      return LinkRejectionText(id: message.id, cause: message.cause, fix: message.fix)
    }

    let env = AppEnvironment(store: store, routes: routes, sections: sections, router: router,
                             onboarding: onboarding, monitoring: monitoring, notices: notices,
                             notifications: notifications)
    envRef.value = env
    // Notification sheets wait while another app modal is up.
    notifications.setPresentationGate { [unowned env] in
      !(env.isAddFlowPresented || env.onboarding.isPresentingConfirmation)
    }
    #if DEBUG
    env.debug = debug
    // Every section must be registered; a missing one renders a placeholder in Release.
    assert(AppSection.allCases.allSatisfy(sections.isRegistered), "every AppSection must be registered")
    #endif
    return env
  }

  /// Loads saved servers, then starts Notifications. In Debug, runs the debug launch sequence around that load:
  /// optional reset, then the load, then the mock servers named on the command line, then the state override.
  func start() async {
    #if DEBUG
    await DebugBootstrap(arguments: debug).run(
      store: store,
      start: { [store] in await store.start() },
      addMock: { [onboarding] url in
        let result = await onboarding.pipeline.add(.debugMock(url))
        switch result {
        case .added, .addedIncompatible, .duplicate, .cancelled:
          break
        case .needsDecision, .refused, .saveFailed:
          Logger.pulse(.store).error("debug.mock.add.failed reason=\(String(describing: result), privacy: .public)")
        }
      })
    // Debug hook: a later change applies the seeded push status here, before Notifications starts.
    #else
    await store.start()
    #endif
    await notifications.start()
    #if DEBUG
    // Debug hook: a later change injects notifications and runs a background refresh here, after start-up.
    #endif
  }

  /// Forwards scene phase changes to the store, then to Monitoring, then to Notifications.
  func scenePhaseChanged(to phase: ScenePhase) {
    switch phase {
    case .active:
      store.sceneDidBecomeActive()
      monitoring.sceneBecameActive()
      notifications.sceneBecameActive()
    case .background:
      store.sceneDidEnterBackground()
      monitoring.sceneEnteredBackground()
      notifications.sceneEnteredBackground()
    default: break
    }
  }

  /// Presents the add-server flow. Used as the `AddServerAction`.
  func presentAddFlow() {
    isAddFlowPresented = true
  }
}

/// A weak reference to the environment, so closures built before `AppEnvironment` exists can read it later
/// without a retain cycle.
@MainActor
private final class AppEnvironmentRef {
  weak var value: AppEnvironment?
}
