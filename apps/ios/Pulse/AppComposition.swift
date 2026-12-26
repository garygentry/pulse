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
import Glance
#if DEBUG
import DebugSupport
@preconcurrency import UserNotifications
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
  /// Glance's coordinator: the app-group mirror and snapshot cache, write hints and the credentialled handshake.
  let glance: GlanceCoordinator

  /// Drives the add-server sheet opened from the server switcher or Settings.
  var isAddFlowPresented = false
  /// The single start-up run, shared by the scene's `.task` and a notification action that arrives before it.
  @ObservationIgnored private var startTask: Task<Void, Never>?

  #if DEBUG
  /// The parsed debug launch arguments; read once by `start()`.
  @ObservationIgnored private var debug = DebugLaunchArguments.parse([])
  /// Posts push-payload fixtures as local notifications, for the launch injection and the debug notify link.
  @ObservationIgnored private(set) var debugInjector = DebugNotificationInjector(add: { request in
    try await UNUserNotificationCenter.current().add(request)
  })
  /// The resolved launch arguments without argv[0], handed to the bootstrap so it can save them as sticky.
  @ObservationIgnored private var debugRawArguments: [String] = []
  /// Whether `debug.gallery.shown` was logged.
  @ObservationIgnored private var didLogWidgetGallery = false
  #endif

  private init(store: ConnectionStore, routes: RouteRegistry, sections: SectionRegistry,
               router: Router, onboarding: OnboardingCoordinator, monitoring: MonitoringCoordinator,
               notices: NoticeCenter, notifications: NotificationsCoordinator, glance: GlanceCoordinator) {
    self.store = store
    self.routes = routes
    self.sections = sections
    self.router = router
    self.onboarding = onboarding
    self.monitoring = monitoring
    self.notices = notices
    self.notifications = notifications
    self.glance = glance
  }

  /// Builds and wires the graph. Never performs I/O; `start()` does.
  static func make(arguments: [String] = ProcessInfo.processInfo.arguments) -> AppEnvironment {
    // 1. Transport and store. Debug builds may admit the loopback mock named on the command line;
    //    Release is always .httpsOnly.
    #if DEBUG
    // Parsed once from the sticky-resolved arguments; the platform, `env.debug` and `start()` all read this value.
    let resolvedArguments = DebugStickyArguments.resolve(arguments)
    let debug = DebugLaunchArguments.parse(resolvedArguments)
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
    #if DEBUG
    // The mock bootstrap in `start()` may switch servers after the saved list loads; launch routes wait for it.
    if !debug.mockServers.isEmpty { router.isLaunchSetupRunning = true }
    #endif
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
    #if DEBUG
    let platform = DebugNotificationsWiring.platform(for: debug, live: .live)
    #else
    let platform = NotificationsPlatform.live
    #endif
    let notifications = NotificationsModule.install(
      store: store, onboarding: onboarding, router: router, monitoring: monitoring, notices: notices,
      otherModalPresented: { [envRef, onboarding] in
        (envRef.value?.isAddFlowPresented ?? false) || onboarding.isPresentingConfirmation
      },
      platform: platform)
    // The app delegate may already hold an APNs token, a tap or a background task; hand them over now.
    NotificationsEntryPoint.shared.fill(notifications)

    // 3c. Glance. Installs the handshake credential provider before the store's first handshake; no I/O until start().
    var glanceDeps = GlanceDependencies(store: store, router: router, monitoring: monitoring,
                                        notifications: notifications, notices: notices)
    // A Live Activity button can launch the app without a scene; it starts the app through the same single flight.
    glanceDeps.startApp = { [envRef] in _ = envRef.value?.startOnce() }
    #if DEBUG
    glanceDeps.debugMockBaseURLs = debug.mockServers
    // Simulator activity push tokens may never arrive against a mock: let the activity adapter supply an all-zero one.
    if !debug.mockServers.isEmpty {
      glanceDeps.liveActivityConfiguration = LiveActivityConfiguration(debugSyntheticTokenAfter: .seconds(2))
    }
    #endif
    let glance = GlanceModule.install(glanceDeps)
    let glanceDiagnostics = GlanceModule.diagnosticsContribution(GlanceDiagnosticsSources(
      store: store,
      pushServerID: { [notifications] in notifications.identity.identity?.server },
      hint: { [glance] id in glance.hints.hint(for: id) },
      lastWrite: { [glance] in glance.writes.lastRecord },
      follows: { [glance] in glance.liveActivities.follows.map(\.mirrored) },
      widgets: glance.diagnosticsWidgets))

    sections.register(.settings, indicator: { [notifications] in notifications.settingsIndicator }) {
      SettingsRoot(contributions: [notifications.settingsContribution],
                   diagnostics: [notifications.diagnosticsContribution, glanceDiagnostics],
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
    // A widget or control tap on "Set up Pulse" (the onboarding route) lands on Settings, then opens the add flow.
    router.addServerPresenter = { [envRef] in envRef.value?.presentAddFlow() }

    let env = AppEnvironment(store: store, routes: routes, sections: sections, router: router,
                             onboarding: onboarding, monitoring: monitoring, notices: notices,
                             notifications: notifications, glance: glance)
    envRef.value = env
    // Launch categories carry the actions last known to be allowed, until start-up settles them; an action arriving
    // before the scene's task starts the app through the same single-flight start.
    NotificationsEntryPoint.shared.launchContributors = { [glance] in [glance.actionContributor] }
    NotificationsEntryPoint.shared.requestAppStart = { [weak env] in _ = env?.startOnce() }
    // Notification sheets wait while another app modal is up, or the current screen's own sheet is still closing.
    notifications.setPresentationGate { [unowned env] in
      !(env.isAddFlowPresented || env.onboarding.isPresentingConfirmation || env.router.isClosingScreenPresentations)
    }
    #if DEBUG
    env.debug = debug
    env.debugRawArguments = Array(resolvedArguments.dropFirst())
    // Every section must be registered; a missing one renders a placeholder in Release.
    assert(AppSection.allCases.allSatisfy(sections.isRegistered), "every AppSection must be registered")
    #endif
    return env
  }

  /// Runs `start()` once per process: every call returns the same task, so the scene's `.task` and an early
  /// notification action never start the app twice.
  @discardableResult
  func startOnce() -> Task<Void, Never> {
    if let startTask { return startTask }
    let task = Task { @MainActor [self] in await start() }
    startTask = task
    return task
  }

  /// Loads saved servers, then starts Notifications, then Glance. In Debug, runs the debug launch sequence around that load:
  /// optional reset, then the load, then the mock servers named on the command line, then the state override.
  func start() async {
    #if DEBUG
    await DebugBootstrap(arguments: debug, rawArguments: debugRawArguments).run(
      store: store,
      start: { [store] in await store.start() },
      prepareMock: { [debug] url in
        if !debug.writesMode.isEmpty { await DebugGlanceWiring.configureWrites(debug.writesMode, mock: url) }
      },
      addMock: { [onboarding] url in
        let result = await onboarding.pipeline.add(.debugMock(url))
        switch result {
        case .added, .addedIncompatible, .duplicate, .cancelled:
          break
        case .needsDecision, .refused, .saveFailed:
          Logger.pulse(.store).error("debug.mock.add.failed reason=\(String(describing: result), privacy: .public)")
        }
      })
    router.isLaunchSetupRunning = false
    // A seeded push status is written before Notifications starts, so start() locates it.
    if let key = debug.seedPushStatus,
       !(await NotificationsDebugSeed.apply(key: key, store: store, platform: notifications.platform, now: Date())) {
      Logger.pulse(.notifications).notice("debug.seed.ignored reason=unknownStatusKey key=\(key, privacy: .public)")
    }
    #else
    await store.start()
    #endif
    await notifications.start()
    await glance.start()
    #if DEBUG
    // After start-up, so the delegate and categories are in place, as for a real push to a running app.
    if !debug.injectNotificationScenarios.isEmpty {
      await debugInjector.injectAtLaunch(debug.injectNotificationScenarios)
    }
    // After Glance has registered the action responder and re-applied categories, and after any injected
    // notifications, so the action reaches the same path a tapped notification action takes.
    if let injection = debug.injectAction {
      await DebugGlanceWiring.injectAction(injection, injector: debugInjector, hintReady: { [notifications, glance] in
        guard let server = notifications.identity.identity?.server else { return true }
        return glance.hints.hint(for: server) != nil
      })
    }
    // After Glance has reconciled the running activities, so a relaunch can push to an adopted activity.
    if let scenario = debug.liveActivityUpdateScenario {
      await DebugGlanceWiring.applyLiveActivityUpdate(scenario, controller: glance.liveActivities)
    }
    if debug.backgroundRefreshNow {
      await notifications.handleBackgroundRefresh(DebugBackgroundRefreshTask())
    }
    #endif
  }

  /// Forwards scene phase changes to the store, then to Monitoring, then to Notifications (then Glance when active).
  func scenePhaseChanged(to phase: ScenePhase) {
    switch phase {
    case .active:
      store.sceneDidBecomeActive()
      monitoring.sceneBecameActive()
      notifications.sceneBecameActive()
      glance.sceneBecameActive()
    case .background:
      store.sceneDidEnterBackground()
      monitoring.sceneEnteredBackground()
      notifications.sceneEnteredBackground()
    default: break
    }
  }

  #if DEBUG
  /// True when the Debug app was launched with the widget-gallery flag: the window shows the gallery, not the shell.
  var showsWidgetGallery: Bool { debug.widgetGallery }

  /// Applies a Live Activity payload fixture from the debug link to the running followed activities.
  func handleDebugLiveActivityLink(_ url: URL) {
    guard let request = DebugLiveActivityLink.request(in: url) else {
      Logger.pulse(.glance).notice("debug.liveactivity.ignored reason=malformedLink")
      return
    }
    Task {
      await DebugGlanceWiring.applyLiveActivityUpdate(request.scenario, isCurrent: request.isCurrent,
                                                      controller: glance.liveActivities)
    }
  }

  /// Logs `debug.gallery.shown` the first time the gallery appears.
  func widgetGalleryShown() {
    guard !didLogWidgetGallery else { return }
    didLogWidgetGallery = true
    Logger.pulse(.glance).notice("debug.gallery.shown")
  }

  /// Handles `pulse://debug/pair?server=<index>&pair=<token>`: hands the token for the saved server at `index` to
  /// the broker's `pair` claimant (the pairing flow). A malformed link or an index with no saved server is logged
  /// and ignored. Never logs the token.
  func handleDebugPairLink(_ url: URL) {
    let logger = Logger.pulse(.notifications)
    guard let request = DebugPairLink.request(in: url) else {
      logger.notice("debug.pair.ignored reason=malformedLink")
      return
    }
    guard store.servers.indices.contains(request.serverIndex) else {
      logger.notice("debug.pair.ignored reason=noServer index=\(request.serverIndex, privacy: .public)")
      return
    }
    onboarding.broker.debugHandOffPair(request.token, to: store.servers[request.serverIndex].id)
    logger.info("debug.pair.handedOff index=\(request.serverIndex, privacy: .public)")
  }
  #endif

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
