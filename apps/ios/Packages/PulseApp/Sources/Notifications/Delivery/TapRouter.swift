import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import Observation
import OSLog
import PulseKit

// MARK: - Seams

/// The router's entry points a tap uses. The `Router` conformance adds no code.
@MainActor
protocol RouteOpening: AnyObject {
  func open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin)
  /// Closes the current screen's own sheets; the presentation gate stays closed until they have left.
  func closeScreenPresentations()
}

extension Router: RouteOpening {}

/// The observable `ConnectionStore` properties a tap reads.
@MainActor
protocol DeliveryStoreView: AnyObject {
  var servers: [SavedServer] { get }
  var active: SavedServer? { get }
  var state: ConnectionState? { get }
}

extension ConnectionStore: DeliveryStoreView {}

// MARK: - Live and reachable

enum Reachability {
  /// Active and `.live`.
  static func isLive(_ id: ServerID, active: ServerID?, state: ConnectionState?) -> Bool {
    guard active == id, case .live? = state else { return false }
    return true
  }

  /// For a handoff: active and `.live`, or `.stale` heard from after the tap.
  static func isReachable(_ id: ServerID, active: ServerID?, state: ConnectionState?, since tappedAt: Date) -> Bool {
    guard active == id, let state else { return false }
    switch state {
    case .live: return true
    case .stale(let lastHeard): return lastHeard > tappedAt
    case .loading, .unreachable, .certificateNotTrusted, .serverUnhealthy, .incompatible: return false
    }
  }
}

// MARK: - The plan

/// What one tap does. `route` is always issued before the sheet is presented.
struct TapPlan: Equatable {
  struct RouteCall: Equatable {
    let path: String
    /// `nil` = the active server.
    let server: ServerID?
    let params: [String: String]
  }

  enum SheetChange: Equatable {
    case dismiss
    case present(SheetSpec)
  }

  let route: RouteCall?
  let sheet: SheetChange
  /// The `action` field of the tap log line.
  let logAction: String
}

/// A sheet to present. Server names are resolved at presentation time.
struct SheetSpec: Equatable {
  let snapshot: PayloadSnapshot
  let label: PayloadOnlyLabel
  let nameServer: ServerID?
  let handoff: PayloadHandoff?
  /// The readiness hold expired: attribute when start-up finishes.
  let awaitingAttribution: Bool
}

/// Opens live alert detail once the push server is reachable. Never persisted.
struct PayloadHandoff: Equatable, Sendable {
  let server: ServerID
  /// Matched `PushLimits.fingerprintPattern`.
  let fingerprint: String
  /// The wall clock at tap. A `.stale` state counts as reachable only after this.
  let tappedAt: Date
}

/// The connection facts a plan depends on.
struct TapContext: Equatable {
  var active: ServerID?
  var state: ConnectionState?
  var saved: Set<ServerID>
}

/// Pure tap planning. Only the paths `alert`, `alerts` and `home` and the key `fp` are ever produced, and a route's
/// server is a saved id or `nil`.
enum TapPlanner {
  /// Route literals; pinned to the monitoring route grammar and the foundation's built-in paths by tests.
  static let alertPath = "alert"
  static let alertsPath = "alerts"
  static let homePath = "home"
  static let fingerprintKey = "fp"

  /// `attribution == nil` means the readiness hold expired.
  static func plan(_ n: InterpretedNotification, attribution: PushAttribution?, context c: TapContext,
                   now: Date) -> TapPlan {
    let snapshot = PayloadSnapshot(n)

    guard let attribution else {
      switch n.destination {
      case .alert, .invalidAlert:
        guard let snapshot else { return home(nil) }
        return sheet(snapshot, .serverUnreachable, name: nil, handoff: nil, awaiting: true,
                     route: nil, action: "sheetUnattributed")
      case .alerts, .home:
        return home(nil)
      }
    }

    var pushID: ServerID?
    var formerSaved: ServerID?
    switch attribution {
    case .pushServer(let key):
      let id = ServerID(raw: key.raw)
      if c.saved.contains(id) { pushID = id }
    case .formerServer(let key):
      let id = ServerID(raw: key.raw)
      if c.saved.contains(id) { formerSaved = id }
    case .pushOff:
      break
    }

    switch n.destination {
    case .alert(let fp) where isFingerprint(fp):
      guard let id = pushID else {
        guard let snapshot else { return home(nil) }
        return sheet(snapshot, .serverNoLongerConnected, name: formerSaved, handoff: nil, awaiting: false,
                     route: nil, action: "sheetNoLongerConnected")
      }
      if Reachability.isLive(id, active: c.active, state: c.state) { return alert(fp, id) }
      guard let snapshot else { return alert(fp, id) }
      let switchCall = c.active == id ? nil : TapPlan.RouteCall(path: homePath, server: id, params: [:])
      return sheet(snapshot, .serverUnreachable, name: id,
                   handoff: PayloadHandoff(server: id, fingerprint: fp, tappedAt: now), awaiting: false,
                   route: switchCall, action: switchCall == nil ? "sheet" : "switchSheet")

    case .alert, .invalidAlert:
      guard let id = pushID else {
        guard let snapshot else { return home(nil) }
        return sheet(snapshot, .serverNoLongerConnected, name: formerSaved, handoff: nil, awaiting: false,
                     route: nil, action: "sheetNoLongerConnected")
      }
      guard let snapshot, !Reachability.isLive(id, active: c.active, state: c.state) else { return home(id) }
      let switchCall = c.active == id ? nil : TapPlan.RouteCall(path: homePath, server: id, params: [:])
      return sheet(snapshot, .serverUnreachable, name: id, handoff: nil, awaiting: false,
                   route: switchCall, action: switchCall == nil ? "sheet" : "switchSheet")

    case .alerts:
      guard let id = pushID else { return home(nil) }
      return TapPlan(route: .init(path: alertsPath, server: id, params: [:]), sheet: .dismiss, logAction: "alerts")

    case .home:
      return home(pushID)
    }
  }

  /// Exactly 16 lowercase hex characters.
  static func isFingerprint(_ fp: String) -> Bool {
    (try? PushLimits.fingerprintPattern.wholeMatch(in: fp)) != nil
  }

  private static func alert(_ fp: String, _ id: ServerID) -> TapPlan {
    TapPlan(route: .init(path: alertPath, server: id, params: [fingerprintKey: fp]), sheet: .dismiss,
            logAction: "alert")
  }

  private static func home(_ id: ServerID?) -> TapPlan {
    TapPlan(route: .init(path: homePath, server: id, params: [:]), sheet: .dismiss, logAction: "home")
  }

  private static func sheet(_ s: PayloadSnapshot, _ label: PayloadOnlyLabel, name: ServerID?,
                            handoff: PayloadHandoff?, awaiting: Bool, route: TapPlan.RouteCall?,
                            action: String) -> TapPlan {
    TapPlan(route: route,
            sheet: .present(SheetSpec(snapshot: s, label: label, nameServer: name, handoff: handoff,
                                      awaitingAttribution: awaiting)),
            logAction: action)
  }
}

// MARK: - The executor

/// Executes tap plans. Raises routes through the router and owns the payload sheet's content. Synchronous on the main
/// actor; never touches the network and holds no client.
///
/// A plan runs in the order dismiss, route, present: when a switch is raised the sheet is not yet set, so the router
/// either dispatches it at once (ready, no modal) or holds it until the sheet's modal hold clears.
///
/// Concurrency: `@MainActor @Observable`. `payload` is the only observable state. Every `withObservationTracking`
/// callback hops to the main actor and checks `trackingGeneration`, so a callback that arrives after the sheet changed
/// is a no-op.
@MainActor @Observable
final class TapRouter {
  /// The payload-only content, or `nil`. One at a time.
  private(set) var payload: PayloadSheetContent?

  @ObservationIgnored private var handoff: PayloadHandoff?
  @ObservationIgnored private var awaitingAttribution = false
  @ObservationIgnored private var deferred: SheetSpec?
  @ObservationIgnored private var trackingGeneration: UInt64 = 0
  @ObservationIgnored private var gateGeneration: UInt64 = 0
  @ObservationIgnored private var presentationGate: @MainActor () -> Bool = { true }
  @ObservationIgnored private let router: any RouteOpening
  @ObservationIgnored private let store: any DeliveryStoreView
  @ObservationIgnored private let now: @Sendable () -> Date
  @ObservationIgnored private let log = Logger.pulse(.notifications)

  init(router: any RouteOpening, store: any DeliveryStoreView, now: @escaping @Sendable () -> Date = { Date() }) {
    self.router = router
    self.store = store
    self.now = now
  }

  /// Plans and executes one tap. `attribution == nil` means the readiness hold expired.
  func handle(_ notification: InterpretedNotification, attribution: PushAttribution?) {
    #if DEBUG
    DebugTapTiming.mark("handled")
    #endif
    let context = TapContext(active: store.active?.id, state: store.state, saved: Set(store.servers.map(\.id)))
    let plan = TapPlanner.plan(notification, attribution: attribution, context: context, now: now())
    let kind = NotificationDelegate.logName(notification.kind)
    let source = Self.logName(attribution)
    log.info("push.tap kind=\(kind, privacy: .public) attribution=\(source, privacy: .public) action=\(plan.logAction, privacy: .public)")
    if case .dismiss = plan.sheet { dismiss() }
    if let call = plan.route {
      router.open(path: call.path, server: call.server, params: call.params, origin: .inApp(operatorInitiated: true))
    }
    if case .present(let spec) = plan.sheet { present(spec) }
  }

  /// `pushServer` / `formerServer` / `pushOff` / `unattributed`. Never the id.
  static func logName(_ attribution: PushAttribution?) -> String {
    switch attribution {
    case .pushServer?: "pushServer"
    case .formerServer?: "formerServer"
    case .pushOff?: "pushOff"
    case nil: "unattributed"
    }
  }

  /// Content is published only while `gate` returns `true`; otherwise it is deferred, latest wins.
  func setPresentationGate(_ gate: @escaping @MainActor () -> Bool) {
    presentationGate = gate
    if deferred != nil { presentDeferredIfOpen() }
  }

  /// The operator dismissed the payload sheet (Done or swipe). Cancels the handoff. Idempotent: after a dismissal by
  /// code `payload` is already `nil` and nothing happens.
  func operatorDismissed() {
    guard payload != nil else { return }
    dismiss()
  }

  /// Push ended for the push server (cleanup): drop any handoff and relabel the open sheet "no longer connected".
  func pushEnded() {
    guard handoff != nil || awaitingAttribution else { return }
    relabelNoLongerConnected()
  }

  /// Start-up finished: attribute a sheet shown after the readiness hold expired, by its delivery date. Only a
  /// still-saved push server changes anything; the sheet is never relabelled "no longer connected" here.
  func attributeLate(_ attribute: (Date) -> PushAttribution) {
    guard awaitingAttribution, let content = payload else { return }
    awaitingAttribution = false
    guard case .pushServer(let key) = attribute(content.snapshot.receivedAt) else { return }
    let id = ServerID(raw: key.raw)
    guard let server = store.servers.first(where: { $0.id == id }) else { return }
    if store.active?.id != id {
      // Held by the sheet's modal hold.
      router.open(path: TapPlanner.homePath, server: id, params: [:], origin: .inApp(operatorInitiated: true))
    }
    let fp = content.snapshot.fingerprint.flatMap { TapPlanner.isFingerprint($0) ? $0 : nil }
    payload = PayloadSheetContent(snapshot: content.snapshot, label: content.label, serverName: server.nickname,
                                  handoffServerName: fp == nil ? nil : server.nickname)
    if let fp {
      trackingGeneration &+= 1
      handoff = PayloadHandoff(server: id, fingerprint: fp, tappedAt: now())
      evaluateHandoff()
      if handoff != nil { armHandoffTracking() }
    }
  }

  // MARK: Sheet lifecycle

  private func present(_ spec: SheetSpec) {
    router.closeScreenPresentations()
    guard presentationGate() else {
      deferred = spec
      armGateTracking()
      return
    }
    deferred = nil
    trackingGeneration &+= 1
    payload = PayloadSheetContent(snapshot: spec.snapshot, label: spec.label,
                                  serverName: nickname(spec.nameServer),
                                  handoffServerName: spec.handoff.flatMap { nickname($0.server) })
    handoff = spec.handoff
    awaitingAttribution = spec.awaitingAttribution
    if handoff != nil {
      evaluateHandoff()
      if handoff != nil { armHandoffTracking() }
    }
  }

  private func nickname(_ id: ServerID?) -> String? {
    id.flatMap { id in store.servers.first { $0.id == id }?.nickname }
  }

  private func dismiss() {
    trackingGeneration &+= 1
    gateGeneration &+= 1
    handoff = nil
    awaitingAttribution = false
    deferred = nil
    payload = nil
  }

  private func armGateTracking() {
    gateGeneration &+= 1
    let generation = gateGeneration
    withObservationTracking {
      _ = presentationGate()
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self, self.gateGeneration == generation else { return }
        self.presentDeferredIfOpen()
      }
    }
  }

  /// Presents the deferred spec when the gate is open; otherwise keeps waiting.
  private func presentDeferredIfOpen() {
    guard let spec = deferred else { return }
    present(spec)
  }

  // MARK: Handoff

  private func armHandoffTracking() {
    let generation = trackingGeneration
    withObservationTracking {
      _ = store.active
      _ = store.state
      _ = store.servers
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self, self.trackingGeneration == generation else { return }
        self.evaluateHandoff()
        if self.handoff != nil { self.armHandoffTracking() }
      }
    }
  }

  private func evaluateHandoff() {
    guard let target = handoff, payload != nil else { return }
    guard store.servers.contains(where: { $0.id == target.server }) else {
      relabelNoLongerConnected()
      return
    }
    guard Reachability.isReachable(target.server, active: store.active?.id, state: store.state,
                                   since: target.tappedAt) else { return }
    dismiss()
    router.open(path: TapPlanner.alertPath, server: target.server,
                params: [TapPlanner.fingerprintKey: target.fingerprint], origin: .inApp(operatorInitiated: true))
    log.info("push.tap kind=alert attribution=pushServer action=handoff")
  }

  private func relabelNoLongerConnected() {
    trackingGeneration &+= 1
    handoff = nil
    awaitingAttribution = false
    payload = payload.map {
      PayloadSheetContent(snapshot: $0.snapshot, label: .serverNoLongerConnected, serverName: $0.serverName,
                          handoffServerName: nil)
    }
  }
}

// MARK: - Coordinator delivery members

extension NotificationsCoordinator {
  /// Re-sets the four categories with the contributor's actions.
  public func register(categoryContributor: any NotificationCategoryContributor) {
    categories.register(categoryContributor)
  }

  /// Adds a responder for notification actions. Takes effect for the next response, including one already held by
  /// the gate at launch.
  public func register(actionResponder: any NotificationActionResponder) {
    actionResponders.append(actionResponder)
    actionGate?.setResponders(actionResponders)
  }

  /// Adds a router offered every default-action tap before the payload is used for routing.
  public func register(localNoticeRouter: any LocalNoticeRouter) {
    localNoticeRouters.append(localNoticeRouter)
  }

  /// Re-sets the four categories from the current contributors, for contributor state changes (a write-hint change).
  public func reapplyCategories() { categories.apply() }

  /// Called by the entry point once, beside `adopt(_:)`.
  func adopt(actions gate: ActionResponseGate) {
    actionGate = gate
    gate.setResponders(actionResponders)
  }

  /// Payload content is published only while `gate` returns `true`. Installed once by the composition root.
  public func setPresentationGate(_ gate: @escaping @MainActor () -> Bool) { tapRouter.setPresentationGate(gate) }

  /// `true` while payload-only content exists.
  var isPresentingPayloadSheet: Bool { tapRouter.payload != nil }

  /// Called by the entry point once: tap responses held at launch are released into the tap router.
  func adopt(_ buffer: PendingResponseBuffer) {
    responseBuffer = buffer
    buffer.attach { [weak self] captured, release in self?.handleReleased(captured, release) }
  }

  /// The last step of `start()`: categories, the badge, then the held tap and late attribution.
  func deliveryDidStart() async {
    categories.apply()
    await badge.start()
    responseBuffer?.markReady()
    actionGate?.markReady { [unowned self] date in self.currentAttribution(for: date) }
    tapRouter.attributeLate { [unowned self] date in self.currentAttribution(for: date) }
  }

  /// Push ended for a server: remove every delivered notification, end the tap handoff, clear the badge. Never fails.
  func performCleanUp() async {
    platform.center.removeAllDelivered()
    tapRouter.pushEnded()
    await badge.clear()
  }

  func handleReleased(_ captured: CapturedResponse, _ release: PendingResponseBuffer.Release) {
    if case .dismiss = captured.action { return }
    // Local notices first: default taps only, and only when the userInfo was JSON.
    if case .open = captured.action, captured.userInfoJSON != nil {
      let userInfo = UserInfoJSON.decode(captured.userInfoJSON)
      if let router = localNoticeRouters.first(where: { $0.claims(userInfo) }) {
        PushLog.logger.info("push.tap kind=localNotice attribution=none action=routed")
        router.route(userInfo)
        return
      }
    }
    let attribution: PushAttribution? = switch release {
    case .ready: currentAttribution(for: captured.notification.deliveredAt)
    case .holdExpired: nil
    }
    tapRouter.handle(captured.notification, attribution: attribution)
  }

  /// Which server a notification delivered at `deliveredAt` belongs to, by the epoch log.
  func currentAttribution(for deliveredAt: Date) -> PushAttribution {
    PushEpochLog.attribute(deliveredAt: deliveredAt, epochs: pushEpochs,
                           current: identity.identity.map { PushServerKey(raw: $0.server.raw) },
                           saved: Set(store.servers.map { PushServerKey(raw: $0.id.raw) }))
  }
}
