import AppShell
import ConnectionStore
import Foundation
import GlanceCore
import GlanceWidgetsUI
import MonitoringCore
import Monitoring
import Notifications
import OSLog
import PulseKit
import SwiftUI

/// Everything Glance needs from the app's composition root.
@MainActor
public struct GlanceDependencies {
  /// The saved servers, the active server and their handshakes.
  public var store: ConnectionStore
  /// The app router.
  public var router: Router
  /// The monitoring module; its active session's overview feeds the app snapshot cache.
  public var monitoring: MonitoringCoordinator
  /// The notifications module; its identity provider names the push server and holds the device credential.
  public var notifications: NotificationsCoordinator
  /// In-app notices.
  public var notices: NoticeCenter
  /// The bundle whose Info.plist holds `PulseAppGroup`.
  public var bundle: Bundle
  /// WidgetKit reloads; `LiveWidgetReloader()` in production.
  public var reloader: any WidgetReloading
  /// Sleeps (debounce, coalescing). `ContinuousClock()` in production.
  public var clock: any Clock<Duration>
  /// Wall clock for hint and snapshot dates.
  public var wallClock: @Sendable () -> Date
  /// Starts the app if nothing has yet (single-flight). A Live Activity button can launch the process without a scene,
  /// so its handler asks for start-up itself. Returns at once.
  public var startApp: @MainActor () -> Void = {}
  #if DEBUG
  /// Every `-PulseDebugMockServer` URL, published in the mirror's debug transport so the widget may reach them.
  public var debugMockBaseURLs: [URL] = []
  /// The Live Activity controller's debug configuration; the app maps its debug flags onto it. Release always uses
  /// `.standard`.
  public var liveActivityConfiguration: LiveActivityConfiguration = .standard
  #endif

  /// Creates the dependencies; the defaults are the production collaborators.
  public init(store: ConnectionStore, router: Router, monitoring: MonitoringCoordinator,
              notifications: NotificationsCoordinator, notices: NoticeCenter, bundle: Bundle = .main,
              reloader: any WidgetReloading = LiveWidgetReloader(), clock: any Clock<Duration> = ContinuousClock(),
              wallClock: @escaping @Sendable () -> Date = { Date() }) {
    self.store = store
    self.router = router
    self.monitoring = monitoring
    self.notifications = notifications
    self.notices = notices
    self.bundle = bundle
    self.reloader = reloader
    self.clock = clock
    self.wallClock = wallClock
  }
}

/// Glance's app-wide owner, held by the app environment.
///
/// Concurrency: `@MainActor`.
@MainActor
public final class GlanceCoordinator {
  /// The only writer of the mirror and follows files.
  public let mirror: MirrorPublisher
  /// The only writer of the app snapshot cache.
  public let snapshots: SnapshotPublisher
  /// Per-server write hints, persisted on the handshake records.
  public let hints: WriteHintStore
  /// The credentialled one-shot handshake for the push server.
  public let refresher: HandshakeRefresher
  /// The single entry point for every phone write.
  public let writes: WriteCoordinator
  /// Alert detail's write controls, installed on the monitoring coordinator.
  public let detailAccessory: GlanceDetailAccessory
  /// The in-place re-posts and failure notices of notification actions (Live Activities post through it too).
  public let notices: GlanceNotices
  /// The firing category's Acknowledge and Silence actions, kept in step with the push server's write hint.
  public let actionContributor: GlanceActionContributor
  /// Every Live Activity this app starts.
  public let liveActivities: LiveActivityController
  /// The widget refresh records Diagnostics › Glance shows (read only).
  public let diagnosticsWidgets: GlanceDiagnosticsModel

  /// The app-group state, for diagnostics.
  public var storage: GlanceStorageStatus {
    guard let groupStore else { return .unavailable }
    return .ok(resolution: groupStore.resolution.kind, lastMirrorError: mirror.lastError,
               lastSnapshotError: snapshots.lastError)
  }

  let groupStore: GroupStore?
  let coalescer: WidgetReloadCoalescer
  private let store: ConnectionStore
  private var startTask: Task<Void, Never>?

  init(store: ConnectionStore, groupStore: GroupStore?, coalescer: WidgetReloadCoalescer, mirror: MirrorPublisher,
       snapshots: SnapshotPublisher, hints: WriteHintStore, refresher: HandshakeRefresher, writes: WriteCoordinator,
       detailAccessory: GlanceDetailAccessory, notices: GlanceNotices, actionContributor: GlanceActionContributor,
       liveActivities: LiveActivityController) {
    self.store = store
    self.groupStore = groupStore
    self.coalescer = coalescer
    self.mirror = mirror
    self.snapshots = snapshots
    self.hints = hints
    self.refresher = refresher
    self.writes = writes
    self.detailAccessory = detailAccessory
    self.notices = notices
    self.actionContributor = actionContributor
    self.liveActivities = liveActivities
    self.diagnosticsWidgets = GlanceDiagnosticsModel(groupStore: groupStore)
  }

  /// Call after `notifications.start()`. Arms every publisher's observation, publishes the mirror once when the
  /// store is loaded, then asks for the `launch` one-shot handshake. Idempotent: later calls await the first.
  ///
  /// Nothing observes or touches files before this runs, so install itself performs no file I/O.
  public func start() async {
    if let startTask { return await startTask.value }
    let task = Task { @MainActor [self] in
      hints.start()
      mirror.start()
      snapshots.start()
      refresher.start()
      if store.isLoaded { await mirror.publishNow() }
      // After the mirror publisher: reconciliation reads and republishes the follows file through it.
      await liveActivities.start()
      refresher.request(.launch)
      // So Diagnostics can show a widget-only group before it is first opened (it then reloads every 5 s).
      await diagnosticsWidgets.reload()
    }
    startTask = task
    await task.value
  }

  /// The scene became active: the `foreground` one-shot check.
  public func sceneBecameActive() {
    refresher.sceneBecameActive()
  }
}

/// Builds and wires Glance.
public enum GlanceModule {
  private static let log = Logger.pulse(.glance)

  /// Builds and wires Glance. No network and no file I/O: container resolution only reads Info.plist and the
  /// environment, and nothing observes or touches files until `GlanceCoordinator.start()`. Call once, after the
  /// notifications module is installed and filled, and before the app calls `store.start()`.
  @MainActor
  public static func install(_ deps: GlanceDependencies) -> GlanceCoordinator {
    install(deps, groupStore: GroupStore.live(bundle: deps.bundle))
  }

  /// Test seam: `groupStore` replaces the resolved app-group container, and `activities` (nil: the system's)
  /// replaces ActivityKit.
  @MainActor
  static func install(_ deps: GlanceDependencies, groupStore: GroupStore?,
                      activities: (any ActivityProviding)? = nil) -> GlanceCoordinator {
    let kind = groupStore?.resolution.kind ?? "unavailable"
    log.info("glance.group.container kind=\(kind, privacy: .public)")

    let identity = deps.notifications.identity
    let bridge = HandshakeCredentialBridge(identity: identity)
    // Before the store's first handshake, so the active push server's handshake carries the credential.
    deps.store.setHandshakeCredentialProvider(bridge)

    let coalescer = WidgetReloadCoalescer(reloader: deps.reloader, clock: deps.clock)
    let hints = WriteHintStore(store: deps.store, identity: identity, wallClock: deps.wallClock)
    #if DEBUG
    let debugTransport = deps.debugMockBaseURLs.isEmpty
      ? nil : GroupMirror.DebugTransport(mockBaseURLs: deps.debugMockBaseURLs)
    #else
    let debugTransport: GroupMirror.DebugTransport? = nil
    #endif
    let mirror = MirrorPublisher(store: deps.store, identity: identity, hints: hints, groupStore: groupStore,
                                 reloader: coalescer, clock: deps.clock, wallClock: deps.wallClock,
                                 debugTransport: debugTransport)
    let snapshots = SnapshotPublisher(monitoring: deps.monitoring, store: deps.store, groupStore: groupStore,
                                      reloader: coalescer)
    let refresher = HandshakeRefresher(store: deps.store, identity: identity, credentials: bridge,
                                       wallClock: deps.wallClock)

    hints.onServerRefusal = { [weak refresher] server in
      refresher?.request(.serverRefusal, for: server)
    }

    // Phone writes.
    let writes = WriteCoordinator(dependencies: .live(store: deps.store, identity: identity, hints: hints,
                                                      monitoring: deps.monitoring))
    let store = deps.store
    let monitoring = deps.monitoring
    let serverName: @MainActor (ServerID) -> String? = { [weak store] id in store?.server(id)?.nickname }
    let notices = GlanceNotices(serverName: serverName)

    // Live Activities: the controller, the intent slots, and capability checks on every mirror publish.
    let liveActivities = makeLiveActivities(deps: deps, identity: identity, mirror: mirror, notices: notices,
                                            writes: writes, activities: activities)
    GlanceIntentHandlers.acknowledge = { [weak liveActivities] ref, receivedAt in
      await liveActivities?.handleAcknowledgeIntent(ref, receivedAt: receivedAt)
    }
    GlanceIntentHandlers.unfollow = { [weak liveActivities] ref in
      await liveActivities?.handleUnfollowIntent(ref)
    }
    mirror.onPublished = { [weak liveActivities] in
      Task { @MainActor in await liveActivities?.capabilitiesChanged() }
    }

    // Alert detail's write controls, with the Follow control in their Follow slot.
    let detailAccessory = makeDetailAccessory(writes: writes, identity: identity, monitoring: deps.monitoring,
                                              liveActivities: liveActivities, serverName: serverName)
    deps.monitoring.alertDetailAccessory = detailAccessory

    // Notification actions: the firing category's actions, the responder that sends them and the router for taps on
    // the failure notices it posts.
    // The push identity is not loaded yet, so the offer starts from the last settled one and is settled again as soon
    // as the identity is known.
    let offers = GlanceActionOfferStore(defaults: deps.notifications.platform.defaults())
    let contributor = GlanceActionContributor(offer: offers.load())
    let settleOffer: @MainActor (WriteHintStore) -> Bool = { hints in
      let offer = GlanceActionContributor.offer(hints.pushServerHint())
      offers.save(offer)
      return contributor.update(offer)
    }
    // Notifications re-sets the categories right after this call.
    deps.notifications.identityDidLoad = { [weak hints] in
      if let hints { _ = settleOffer(hints) }
    }
    deps.notifications.register(categoryContributor: contributor)
    deps.notifications.register(actionResponder: ActionResponder(dependencies: .init(
      writes: writes, notices: notices, serverName: serverName,
      estateClock: { [weak monitoring] id in estateClock(for: id, monitoring: monitoring) },
      background: LiveBackgroundAssertions())))
    deps.notifications.register(localNoticeRouter: GlanceNoticeRouter(
      router: deps.router, retries: writes,
      savedServers: { [weak store] in
        guard let store, store.isLoaded else { return nil }
        return Set(store.servers.map(\.id))
      },
      now: { Date() }))

    // The single hint-change slot, assigned once here; every consumer composes into this closure. Never assign it
    // again.
    let notifications = deps.notifications
    hints.onChange = { [weak mirror, weak hints, weak notifications, weak liveActivities] in
      mirror?.setNeedsPublish()
      // The Live Activity view reads the hint at render: re-render so Acknowledge follows it.
      if let liveActivities { Task { @MainActor in await liveActivities.refreshRenderedActivities() } }
      guard let hints else { return }
      if settleOffer(hints) { notifications?.reapplyCategories() }
    }

    deps.store.register(removalParticipant: GlanceRemovalParticipant(mirror: mirror, liveActivities: liveActivities,
                                                                     groupStore: groupStore, reloader: coalescer))

    return GlanceCoordinator(store: deps.store, groupStore: groupStore, coalescer: coalescer, mirror: mirror,
                             snapshots: snapshots, hints: hints, refresher: refresher, writes: writes,
                             detailAccessory: detailAccessory, notices: notices, actionContributor: contributor,
                             liveActivities: liveActivities)
  }

  /// A server's estate clock for notice copy: the active session's clock when it belongs to that server, else UTC.
  /// No other per-server estate zone is kept, so a non-active server's times read in UTC.
  @MainActor
  static func estateClock(for server: ServerID, monitoring: MonitoringCoordinator?) -> EstateClock {
    guard let session = monitoring?.session, session.server.id == server else { return .utc }
    return session.clock
  }

  /// Builds alert detail's write controls. Times use the active session's estate clock, else UTC. With
  /// `liveActivities`, the Follow slot holds the Follow control and the stop-following dialog, which read the
  /// controller from the environment.
  @MainActor
  static func makeDetailAccessory(writes: WriteCoordinator, identity: any WriteCredentialSource,
                                  monitoring: MonitoringCoordinator, liveActivities: LiveActivityController? = nil,
                                  serverName: @escaping @MainActor (ServerID) -> String? = { _ in nil })
    -> GlanceDetailAccessory {
    var followContent: (@MainActor (ActiveAlert, ServerID) -> AnyView)?
    var followDialog: (@MainActor (ActiveAlert, ServerID) -> AnyView)?
    if let liveActivities {
      followContent = { [weak monitoring] alert, server in
        followView(alert: alert, server: server, monitoring: monitoring, controller: liveActivities,
                   serverName: serverName(server))
      }
      followDialog = { alert, _ in
        AnyView(Color.clear.stopFollowingPicker(for: alert.fingerprint).environment(liveActivities))
      }
    }
    return GlanceDetailAccessory(coordinator: writes, credentials: identity,
                                 clock: { [weak monitoring] in monitoring?.session?.clock ?? .utc },
                                 followContent: followContent, followDialog: followDialog)
  }

  /// The Follow control for `alert`, reading `controller` from the environment.
  @MainActor
  static func followView(alert: ActiveAlert, server: ServerID, monitoring: MonitoringCoordinator?,
                         controller: LiveActivityController, serverName: String?) -> AnyView {
    let silences = silences(of: alert, server: server, monitoring: monitoring)
    let button = FollowButton(alert: alert, silences: silences, server: server, serverName: serverName)
    return AnyView(button.environment(controller))
  }

  /// The listed silences silencing `alert`, in `silencedBy` order, from the active session's alerts when it shows
  /// `server`; else none.
  @MainActor
  static func silences(of alert: ActiveAlert, server: ServerID, monitoring: MonitoringCoordinator?) -> [ActiveSilence] {
    guard let session = monitoring?.session, session.server.id == server,
          let listed = session.alerts.value?.silences else { return [] }
    return alert.silencedBy.compactMap { id in listed.first { $0.id == id } }
  }

  /// Builds the Live Activity controller from the app's collaborators.
  @MainActor
  static func makeLiveActivities(deps: GlanceDependencies, identity: DeviceIdentityProvider, mirror: MirrorPublisher,
                                 notices: GlanceNotices, writes: WriteCoordinator,
                                 activities: (any ActivityProviding)?) -> LiveActivityController {
    #if DEBUG
    let configuration = deps.liveActivityConfiguration
    #else
    let configuration = LiveActivityConfiguration.standard
    #endif
    let store = deps.store
    let dependencies = LiveActivityDependencies(
      pushServer: { [weak identity] in identity?.identity?.server },
      credential: { [weak identity] id in identity?.credential(for: id) },
      identityChanges: { [weak identity] in
        identity?.changes() ?? AsyncStream { $0.finish() }
      },
      capabilities: { [weak store] id in store?.capabilities(of: id) ?? [] },
      transport: { [weak store] id in
        guard let store, let saved = store.server(id) else { return nil }
        return store.makeClient(for: saved.baseURL)
      },
      activities: activities ?? SystemActivityProvider(configuration: configuration),
      mirror: mirror, notices: notices, writes: writes, startApp: deps.startApp, clock: deps.clock,
      now: deps.wallClock)
    return LiveActivityController(dependencies: dependencies, configuration: configuration)
  }
}
