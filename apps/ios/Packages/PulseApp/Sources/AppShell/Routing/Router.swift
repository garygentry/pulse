import ConnectionStore
import Observation
import OSLog
import PulseKit
import SwiftUI

/// The deep-link router and the owner of the shell's navigation state: the selected tab and one `NavigationPath` per
/// tab.
///
/// Every route is untrusted input. It is parsed and validated before anything happens, the router never adds a
/// server, and every failure is shown to the operator (never silent, never a crash). A route that names a non-active
/// server asks first, unless an operator-initiated in-app action raised it; a switch is always visible.
///
/// Concurrency: `@MainActor @Observable`. All entry points are synchronous and return immediately; server switches
/// run in main-actor `Task`s. Nothing here performs network I/O.
@MainActor @Observable
public final class Router {
  // MARK: Public state

  /// Set by the composition root to present onboarding's confirm sheet for a validated connect link.
  /// Before calling it, the router closes the server switcher and any pending switch question, and waits for the
  /// switcher sheet to finish dismissing, so the confirm sheet can present.
  /// `nil` is a composition error: Debug traps, Release shows the malformed-link alert.
  @ObservationIgnored
  public var connectLinkHandler: (@MainActor (ConnectLink, RouteOrigin) -> Void)?

  /// Set by the composition root to the cause-and-fix text for a connect link that failed validation.
  /// The router shows it in its own alert: the cause as the title, the fix as the message.
  /// `nil` falls back to the generic "Couldn't open link" / "This connect link isn't valid."
  @ObservationIgnored
  public var linkRejectionMessage: (@MainActor (LinkRejection) -> LinkRejectionText)?

  /// Set by the composition root to present the add-server flow. Called on the next main-actor turn after an
  /// `onboarding` route lands on Settings, so the tab switch commits before the sheet presents.
  /// `nil` lands on Settings only.
  @ObservationIgnored
  public var addServerPresenter: (@MainActor () -> Void)?

  /// Set by the composition root while one of its own sheets is up (connect confirmation, add flow). App routes are
  /// held while `true` and delivered when it turns `false` and the sheet has left the screen.
  public var isAppModalPresented: Bool = false {
    didSet {
      if oldValue, !isAppModalPresented { deliverPendingIfPossible() }
    }
  }

  /// How many app sheets are on screen, from their first appearance to the end of their dismissal animation. A sheet's
  /// presenting state clears before the sheet is gone, and SwiftUI can leave a screen pushed in between blank for good,
  /// so app routes are also held until the last sheet has left. Reported by `holdsAppRoutesWhileOnScreen()`.
  @ObservationIgnored private var sheetsOnScreen = 0

  /// The sheets and dialogs that sections and details have on screen, and the router's own switch question and
  /// failure alert, each with the call that closes it. Reported by `closesForAppRoutes()`. App routes are held until
  /// all of them have left.
  @ObservationIgnored private var screenPresentations: [UUID: @MainActor () -> Void] = [:]
  /// A confirmed switch waiting for them to leave before it pushes its screen.
  @ObservationIgnored private var presentationWaiters: [CheckedContinuation<Void, Never>] = []

  /// `true` from `closeScreenPresentations()` until the last of them has left the screen and a route held for them has
  /// been received. The composition root presents nothing of its own meanwhile.
  public private(set) var isClosingScreenPresentations = false
  @ObservationIgnored private var closeLimit: Task<Void, Never>?

  /// Set by the composition root while its launch set-up may still change the active server (the Debug mock
  /// bootstrap re-activates its last mock after the saved list loads). App routes are held while `true` and
  /// delivered when it turns `false`, so a route received at launch lands on the set-up's final state.
  public var isLaunchSetupRunning: Bool = false {
    didSet {
      if oldValue, !isLaunchSetupRunning { deliverPendingIfPossible() }
    }
  }

  /// The selected tab. Bound to `TabView(selection:)`.
  public var selectedSection: AppSection = .overview

  // MARK: Internal state

  /// One navigation path per section.
  var paths = SectionPaths()
  /// A route received before it could be delivered; latest wins.
  private(set) var pending: PendingRoute?
  /// What `RootView` last reported.
  private(set) var readiness: ShellReadiness = .launching
  /// The router's failure alert, presented by `RootView`.
  var alert: RouteAlert?
  /// A pending "switch server?" question, presented by `RootView`.
  var switchConfirmation: SwitchConfirmation?
  /// The transient "Switched to <nickname>" banner, presented by `RootView`.
  var banner: SwitchBannerModel?
  /// The `ServerSwitcher` sheet, presented by `RootView`.
  var isSwitcherPresented: Bool = false

  /// The server the monitoring paths belong to.
  @ObservationIgnored private var pathsServer: ServerID?
  /// Bumped per dispatched route; a later route wins over an earlier one still switching.
  @ObservationIgnored private(set) var routeGeneration = 0
  /// A connect-link handoff waiting for the switcher to close.
  @ObservationIgnored private var afterSwitcherDismiss: (@MainActor () -> Void)?

  @ObservationIgnored private let directory: any ServerDirectory
  @ObservationIgnored private let routes: RouteRegistry
  @ObservationIgnored private let clock: any Clock<Duration>
  /// Returns a check of whether what is on top of the screen now is still presented.
  @ObservationIgnored private let watchTopPresentation: @MainActor () -> @MainActor () -> Bool
  @ObservationIgnored private let onProgrammerError: @MainActor (String) -> Void
  /// Deliveries and switches still running; `settle()` awaits them (tests).
  @ObservationIgnored private var work: [Task<Void, Never>] = []
  @ObservationIgnored private var bannerTask: Task<Void, Never>?

  private var log: Logger { Logger.pulse(.routing) }

  // MARK: Init

  /// Creates the router over the app's store and route registry.
  public convenience init(store: ConnectionStore, routes: RouteRegistry) {
    self.init(directory: store, routes: routes, clock: ContinuousClock(),
              watchTopPresentation: PresentationProbe.watchTop)
  }

  /// Test seam: the store surface the router needs, an injectable clock, a watch on what is presented on top, and a
  /// recorder that replaces the Debug trap for composition errors.
  init(directory: any ServerDirectory, routes: RouteRegistry, clock: any Clock<Duration>,
       watchTopPresentation: @escaping @MainActor () -> @MainActor () -> Bool = { { false } },
       onProgrammerError: @escaping @MainActor (String) -> Void = { assertionFailure($0) }) {
    self.directory = directory
    self.routes = routes
    self.clock = clock
    self.watchTopPresentation = watchTopPresentation
    self.onProgrammerError = onProgrammerError
  }

  // MARK: Entry points

  /// Opens a `pulse://` URL. Never throws and never traps; every failure is shown.
  /// - Parameter origin: `.external` for `onOpenURL`; features pass `.inApp(operatorInitiated:)`.
  public func open(_ url: URL, origin: RouteOrigin) {
    switch RouteParser.parse(url) {
    case .failure(let error):
      fail(.route(error), path: nil, landOnOverview: true)
    case .success(.connect(let raw)):
      logReceived(kind: "connect", path: nil, origin: origin)
      if directory.isLoaded { dispatchConnect(raw, origin: origin) } else { hold(.connect(raw, origin)) }
    case .success(.open(let route)):
      logReceived(kind: "open", path: route.path, origin: origin)
      receive(route, origin: origin)
    }
  }

  /// Opens a URL delivered by the system (`onOpenURL`). Never throws, never traps.
  ///
  /// - `pulse://open/…?via=glance&server=<saved id>` (a widget or control tap): the marker is removed and the route
  ///   opens with `.inApp(operatorInitiated: true)`, so a different server is switched to at once, with the visible
  ///   "Switched to {nickname}" banner.
  /// - Any other URL, including `via=glance` without a saved `server=`: exactly `open(url, origin: .external)`,
  ///   which asks before switching.
  ///
  /// The "saved" check runs at arrival. A server removed before a held route delivers fails as `.unknownServer`.
  public func openSystemURL(_ url: URL) {
    guard case .success(.open(let route)) = RouteParser.parse(url),
          route.params[Router.viaKey] == Router.glanceMarker
    else {
      open(url, origin: .external)
      return
    }
    var params = route.params
    params[Router.viaKey] = nil
    let stripped = ParsedAppRoute(path: route.path, selector: route.selector, params: params)
    if case .id = route.selector, !directory.isLoaded {
      // A widget tap usually cold-launches the app, so the URL arrives before the saved list has loaded. The
      // "saved" check cannot run yet: hold the route unclassified and classify it once the list is loaded.
      hold(.glance(stripped))
      return
    }
    receiveGlance(stripped)
  }

  /// Classifies a `via=glance` route (marker already removed) against the loaded saved list and receives it.
  private func receiveGlance(_ route: ParsedAppRoute) {
    let saved: Bool
    if case .id(let id) = route.selector, directory.isLoaded, directory.servers.contains(where: { $0.id == id }) {
      saved = true
    } else {
      saved = false
    }
    let origin: RouteOrigin = saved ? .inApp(operatorInitiated: true) : .external
    logReceived(kind: "open", path: route.path, origin: origin)
    Logger.pulse(.glance).info("glance.route.glance saved=\(saved, privacy: .public)")
    receive(route, origin: origin)
  }

  /// Opens an app route without building a URL (for example from a notification tap).
  /// - Parameters:
  ///   - path: a registered path, normalised as the route parser does; an invalid one fails as `.malformed`.
  ///   - server: the server it belongs to; `nil` means the active server.
  ///   - params: handler params; `server` and `url` keys are removed.
  public func open(path: String, server: ServerID?, params: [String: String], origin: RouteOrigin) {
    guard let normalised = RouteParser.normalisePath(path) else {
      fail(.route(.malformed), path: nil, landOnOverview: true)
      return
    }
    var params = params
    params["server"] = nil
    params["url"] = nil
    logReceived(kind: "open", path: normalised, origin: origin)
    receive(ParsedAppRoute(path: normalised, selector: server.map(ServerSelector.id) ?? .active, params: params),
            origin: origin)
  }

  /// Empties `section`'s navigation path.
  public func popToRoot(_ section: AppSection) {
    paths[section] = NavigationPath()
  }

  // MARK: Shell hooks

  /// `RootView` reports readiness on every change.
  func setReadiness(_ new: ShellReadiness) {
    let old = readiness
    readiness = new
    if old == .ready, new != .ready {
      // The last server was removed: nothing on screen belongs to a server any more.
      paths = SectionPaths()
      selectedSection = .overview
      switchConfirmation = nil
      isSwitcherPresented = false
      pathsServer = nil
    }
    deliverPendingIfPossible()
  }

  /// `RootView` reports the active server id on every change (initial included). Detail screens of the previous
  /// server are dropped; Settings keeps its path.
  func noteActiveServer(_ id: ServerID?) {
    if id != pathsServer {
      for section in AppSection.allCases where section.isMonitoring { paths[section] = NavigationPath() }
      pathsServer = id
    }
    deliverPendingIfPossible()
  }

  /// The confirmation dialog's "Switch" button.
  func confirmSwitch() {
    guard let confirmation = switchConfirmation else { return }
    switchConfirmation = nil
    track {
      await self.performSwitch(to: confirmation.server.id, then: confirmation.destination,
                               routePath: confirmation.routePath, origin: confirmation.origin,
                               generation: confirmation.generation)
    }
  }

  /// The confirmation dialog's "Cancel" button, or any other dismissal.
  func declineSwitch() {
    guard let confirmation = switchConfirmation else { return }
    switchConfirmation = nil
    log.notice(
      "route.switch server=\(confirmation.server.id, privacy: .public) origin=\(confirmation.origin.logName, privacy: .public) confirmed=false")
  }

  /// Shows the banner for `ShellTiming.switchBanner`. Also used by `ServerSwitcher` after its own switch.
  func showSwitchBanner(nickname: String) {
    let model = SwitchBannerModel(id: UUID(), nickname: nickname)
    banner = model
    var announcement = AttributedString(String(localized: ShellStrings.bannerSwitched(nickname: nickname)))
    announcement.accessibilitySpeechAnnouncementPriority = .high
    AccessibilityNotification.Announcement(announcement).post()

    bannerTask?.cancel()
    let clock = clock
    bannerTask = Task { [weak self] in
      do { try await Router.sleep(on: clock, for: ShellTiming.switchBanner) } catch { return }
      guard let self, self.banner?.id == model.id else { return }
      self.banner = nil
    }
  }

  /// An app sheet's content appeared.
  func sheetAppeared() { sheetsOnScreen += 1 }

  /// An app sheet's content is gone. Delivers a route held for it.
  func sheetDisappeared() {
    sheetsOnScreen = max(0, sheetsOnScreen - 1)
    if sheetsOnScreen == 0 { deliverPendingIfPossible() }
  }

  /// Closes every sheet and dialog a section or detail has on screen; what the operator typed in one is lost. Called
  /// for every app route, and by a feature about to present over the shell, because such a sheet would cover the route's
  /// screen or keep the feature's own sheet from presenting. Does nothing when none is up.
  public func closeScreenPresentations() {
    guard !screenPresentations.isEmpty, !isClosingScreenPresentations else { return }
    isClosingScreenPresentations = true
    for close in screenPresentations.values { close() }
    armCloseLimit()
  }

  /// Stops waiting for the presentations on screen after `ShellTiming.presentationCloseLimit`.
  private func armCloseLimit() {
    closeLimit?.cancel()
    let clock = clock
    closeLimit = Task { [weak self] in
      do { try await Router.sleep(on: clock, for: ShellTiming.presentationCloseLimit) } catch { return }
      guard let self, !Task.isCancelled, !self.screenPresentations.isEmpty else { return }
      // One of them never reported leaving. Deliver under it rather than never.
      self.log.error("route.presentation.stuck count=\(self.screenPresentations.count, privacy: .public)")
      self.screenPresentations.removeAll()
      self.screenPresentationsLeft()
    }
  }

  /// Returns once no sheet or dialog of the screen, and neither of the router's own, is on screen or still leaving.
  /// A push made under one that is still leaving can show a blank screen that stays.
  private func screenPresentationsGone() async {
    guard !screenPresentations.isEmpty else { return }
    if !isClosingScreenPresentations { armCloseLimit() }
    await withCheckedContinuation { presentationWaiters.append($0) }
  }

  /// A section's or detail's sheet or dialog is on screen. `close` dismisses it.
  func screenPresentationAppeared(_ id: UUID, close: @escaping @MainActor () -> Void) {
    screenPresentations[id] = close
    if isClosingScreenPresentations { close() }  // it opened while the others were closing
  }

  /// It has left the screen.
  func screenPresentationDisappeared(_ id: UUID) {
    guard screenPresentations.removeValue(forKey: id) != nil, screenPresentations.isEmpty else { return }
    screenPresentationsLeft()
  }

  /// An alert or confirmation dialog has started to close. SwiftUI does not report the end of that, so it counts as on
  /// screen until UIKit no longer presents what is on top now, which is the dialog. A sheet or alert that follows it
  /// does not keep it counted.
  func screenDialogClosing(_ id: UUID) {
    let isStillPresented = watchTopPresentation()
    let clock = clock
    Task { [weak self] in
      repeat {
        try? await Router.sleep(on: clock, for: ShellTiming.dialogPoll)
      } while isStillPresented() && self?.screenPresentations[id] != nil
      self?.screenPresentationDisappeared(id)
    }
  }

  private func screenPresentationsLeft() {
    closeLimit?.cancel()
    closeLimit = nil
    deliverPendingIfPossible()
    // Resumed after the delivery was started, and run before it: a held route is received after a confirmed switch
    // has pushed, so the later route wins.
    let waiters = presentationWaiters
    presentationWaiters.removeAll()
    for waiter in waiters { waiter.resume() }
    guard isClosingScreenPresentations else { return }
    track {
      await Task.yield()  // after the delivery above
      self.isClosingScreenPresentations = false
    }
  }

  /// The switcher sheet's `onDismiss`. Runs a connect-link handoff deferred until the sheet had closed.
  func switcherDidDismiss() {
    let handoff = afterSwitcherDismiss
    afterSwitcherDismiss = nil
    handoff?()
  }

  /// Awaits every delivery and switch the router has started, including ones they start in turn (tests).
  func settle() async {
    while !work.isEmpty {
      let running = work
      work.removeAll()
      for task in running { await task.value }
    }
  }

  // MARK: Connect links

  private func dispatchConnect(_ raw: String, origin: RouteOrigin) {
    switch ConnectLink.parse(raw) {
    case .success(let link):
      guard let handler = connectLinkHandler else {
        onProgrammerError("Router.connectLinkHandler is not set")
        fail(.route(.malformed), path: nil, landOnOverview: false)
        return
      }
      switchConfirmation = nil  // a link supersedes a pending switch question
      if isSwitcherPresented || afterSwitcherDismiss != nil {
        // One sheet per presenter chain: hand off only once the switcher has finished dismissing. A deferred
        // handoff means the dismissal is still running; a newer link replaces it (latest wins).
        afterSwitcherDismiss = { handler(link, origin) }
        isSwitcherPresented = false
      } else {
        handler(link, origin)  // confirmation sheet; nothing is saved yet
      }
    case .failure(let rejection):
      fail(.linkRejected(rejection), path: nil, landOnOverview: false)
    }
  }

  // MARK: App routes

  private func receive(_ route: ParsedAppRoute, origin: RouteOrigin) {
    if route.path == Router.onboardingPath, readiness == .onboarding {
      logOnboardingShowing()  // onboarding is already the screen
      return
    }
    // A route supersedes the switcher and any sheet of the current screen, and waits until they have left the screen.
    isSwitcherPresented = false
    closeScreenPresentations()
    guard readiness == .ready, !holdsAppRoutes else {
      hold(.app(route, origin))
      return
    }
    dispatch(route, origin: origin)
  }

  private func dispatch(_ route: ParsedAppRoute, origin: RouteOrigin) {
    // 1. Resolve the server.
    let target: ServerID
    switch route.selector {
    case .active:
      guard let active = directory.active?.id else {
        hold(.app(route, origin))  // not expected when ready; holding is the safe choice
        return
      }
      target = active
    case .id(let id):
      guard directory.servers.contains(where: { $0.id == id }) else {
        fail(.route(.unknownServer), path: route.path, landOnOverview: true)
        return
      }
      target = id
    case .address(let raw):
      guard case .success(let url) = AddressNormaliser.normaliseBase(raw),
            let server = directory.servers.first(where: { $0.baseURL.absoluteString == url.absoluteString })
      else {
        fail(.route(.unknownServer), path: route.path, landOnOverview: true)
        return
      }
      target = server.id
    }

    // 2. Find the handler.
    guard let handler = routes.handler(for: route.path) else {
      fail(.route(.unknownPath(route.path)), path: route.path, landOnOverview: true)
      return
    }

    // 3. Run the handler, before any switch: a bad route never prompts or switches.
    let destination: RouteDestination
    do {
      destination = try handler(RouteRequest(path: route.path, server: target, params: route.params, origin: origin))
    } catch {
      fail(.route(error), path: route.path, landOnOverview: true)
      return
    }

    routeGeneration += 1
    let generation = routeGeneration

    // 4. Same server.
    if target == directory.active?.id {
      switchConfirmation = nil
      navigate(destination, server: target, routePath: route.path)
      return
    }

    // 5. Different server: the origin decides between asking and a visible switch.
    guard let server = directory.servers.first(where: { $0.id == target }) else {
      fail(.route(.unknownServer), path: route.path, landOnOverview: true)
      return
    }
    if origin.isOperatorInitiated {
      switchConfirmation = nil
      track {
        await self.performSwitch(to: target, then: destination, routePath: route.path, origin: origin,
                                 generation: generation)
      }
    } else {
      switchConfirmation = SwitchConfirmation(id: UUID(), server: server, destination: destination,
                                              routePath: route.path, origin: origin, generation: generation)
    }
  }

  private func performSwitch(to id: ServerID, then destination: RouteDestination, routePath: String,
                             origin: RouteOrigin, generation: Int) async {
    await directory.switchTo(id)
    guard directory.active?.id == id, let server = directory.servers.first(where: { $0.id == id }) else {
      fail(.switchFailed, path: nil, landOnOverview: true)  // removed meanwhile, or the switch did not take
      return
    }
    log.notice(
      "route.switch server=\(id, privacy: .public) origin=\(origin.logName, privacy: .public) confirmed=true")
    showSwitchBanner(nickname: server.nickname)  // a switch is always visible
    guard generation == routeGeneration else { return }  // a later route arrived; it wins
    // The question that was just answered is still leaving the screen.
    await screenPresentationsGone()
    guard generation == routeGeneration, directory.active?.id == id else { return }
    navigate(destination, server: id, routePath: routePath)
  }

  /// Selects the destination's tab and replaces its path. Other tabs are untouched. An `onboarding` route that
  /// lands on Settings then presents the add-server flow on the next main-actor turn.
  private func navigate(_ destination: RouteDestination, server: ServerID, routePath: String) {
    isSwitcherPresented = false
    pathsServer = server
    selectedSection = destination.section
    if destination.section.isMonitoring, directory.state?.isIncompatible == true {
      // The incompatible state is what the operator sees; no monitoring screen is pushed.
      paths[destination.section] = NavigationPath()
    } else {
      paths[destination.section] = Router.makePath(destination.path)
    }
    if routePath == Router.onboardingPath, destination.section == .settings, let presenter = addServerPresenter {
      track {
        await Task.yield()  // let the tab switch commit before the sheet presents
        presenter()
      }
    }
  }

  /// Appends each element with its concrete type, so `navigationDestination(for: T.self)` matches and the path
  /// stays `Codable`. `AnyRouteElement.init` only admits `Hashable & Codable` values, so the first cast succeeds;
  /// passing the opened existential to `append` keeps the concrete type.
  static func makePath(_ elements: [AnyRouteElement]) -> NavigationPath {
    var path = NavigationPath()
    for element in elements {
      if let value = element.base.base as? any (Hashable & Codable) {
        path.append(value)
      } else if let value = element.base.base as? any Hashable {
        path.append(value)
      }
    }
    return path
  }

  // MARK: Pending routes

  /// App routes wait while a sheet or dialog is up or still leaving, or the launch set-up is running.
  private var holdsAppRoutes: Bool {
    isAppModalPresented || sheetsOnScreen > 0 || !screenPresentations.isEmpty || isLaunchSetupRunning
  }

  private func hold(_ route: PendingRoute) {
    let replaced = pending != nil
    pending = route
    log.info("route.pending.held kind=\(route.kind, privacy: .public) replaced=\(replaced, privacy: .public)")
  }

  private func deliverPendingIfPossible() {
    guard readiness != .launching, let held = pending else { return }
    switch held {
    case .connect(let raw, let origin):
      pending = nil
      track {
        await Task.yield()
        if self.directory.isLoaded {
          self.dispatchConnect(raw, origin: origin)
        } else {
          self.hold(.connect(raw, origin))
        }
      }
    case .app(let route, let origin):
      if route.path == Router.onboardingPath, readiness == .onboarding {
        // Onboarding is already the screen; delivering it later would open Add after the first server is saved.
        pending = nil
        logOnboardingShowing()
        return
      }
      guard readiness == .ready, !holdsAppRoutes else { return }
      pending = nil
      track {
        await Task.yield()  // let each NavigationStack attach its path binding first
        self.receive(route, origin: origin)
      }
    case .glance(let route):
      guard directory.isLoaded, !isLaunchSetupRunning else { return }
      pending = nil
      track {
        await Task.yield()
        self.receiveGlance(route)
      }
    }
  }

  // MARK: Failures

  private func fail(_ reason: RouteAlert.Reason, path: String?, landOnOverview: Bool) {
    log.notice("route.failed error=\(reason.caseName, privacy: .public) path=\(path ?? "none", privacy: .public)")
    alert = makeAlert(reason)
    if landOnOverview, readiness == .ready {
      selectedSection = .overview
      paths[.overview] = NavigationPath()
    }
  }

  private func makeAlert(_ reason: RouteAlert.Reason) -> RouteAlert {
    let title = ShellStrings.routeAlertTitle
    let identifier = "route.alert"
    switch reason {
    case .route(let error):
      return RouteAlert(id: UUID(), reason: reason, title: title, message: Router.message(for: error),
                        accessibilityIdentifier: identifier)
    case .switchFailed:
      return RouteAlert(id: UUID(), reason: reason, title: title, message: ShellStrings.routeSwitchFailed,
                        accessibilityIdentifier: identifier)
    case .linkRejected(let rejection):
      if let text = linkRejectionMessage?(rejection) {
        return RouteAlert(id: UUID(), reason: reason, title: text.cause, message: text.fix,
                          accessibilityIdentifier: "rejection.\(text.id)")
      }
      return RouteAlert(id: UUID(), reason: reason, title: title, message: ShellStrings.routeLinkRejectedGeneric,
                        accessibilityIdentifier: identifier)
    }
  }

  /// The alert message for a route error. `.notReady` is never shown in normal flow; a handler that throws it is
  /// treated as malformed.
  static func message(for error: RouteError) -> LocalizedStringResource {
    switch error {
    case .malformed, .notReady: ShellStrings.routeMalformed
    case .unknownPath: ShellStrings.routeUnknownPath
    case .unknownServer: ShellStrings.routeUnknownServer
    case .invalidParameters: ShellStrings.routeInvalidParameters
    case .destinationNotFound: ShellStrings.routeDestinationNotFound
    }
  }

  // MARK: Helpers

  private func logReceived(kind: String, path: String?, origin: RouteOrigin) {
    // The path is the normalised one (it matches the path grammar, so it carries no address);
    // the URL, its params and link text are never logged.
    log.info(
      "route.received kind=\(kind, privacy: .public) path=\(path ?? "none", privacy: .public) origin=\(origin.logName, privacy: .public) operatorInitiated=\(origin.isOperatorInitiated, privacy: .public)")
  }

  private func logOnboardingShowing() {
    Logger.pulse(.glance).info("glance.route.onboarding.showing")
  }

  /// The query key a widget or control tap carries, and its value.
  static let viaKey = "via"
  static let glanceMarker = "glance"
  /// The built-in route that opens the add-server flow.
  static let onboardingPath = "onboarding"

  private func track(_ operation: @escaping @MainActor () async -> Void) {
    work.removeAll { $0.isCancelled }
    work.append(Task { @MainActor in await operation() })
  }

  private static func sleep<C: Clock>(on clock: C, for duration: Duration) async throws where C.Duration == Duration {
    try await clock.sleep(until: clock.now.advanced(by: duration), tolerance: nil)
  }
}

/// Localised cause-and-fix text for a rejected connect link, supplied through `Router.linkRejectionMessage`.
/// Mirrors the fields of Onboarding's rejection message without AppShell depending on Onboarding.
public struct LinkRejectionText: Sendable, Equatable {
  /// Stable message id, e.g. `link.notHTTPS`. The alert's accessibility identifier is `rejection.<id>`.
  public let id: String
  /// What is wrong. Shown as the alert title.
  public let cause: LocalizedStringResource
  /// What to do about it. Shown as the alert message.
  public let fix: LocalizedStringResource

  public init(id: String, cause: LocalizedStringResource, fix: LocalizedStringResource) {
    self.id = id
    self.cause = cause
    self.fix = fix
  }
}

// MARK: - Internal types

/// The store surface the router needs.
@MainActor
protocol ServerDirectory: AnyObject {
  var isLoaded: Bool { get }
  var servers: [SavedServer] { get }
  var active: SavedServer? { get }
  var state: ConnectionState? { get }
  func switchTo(_ id: ServerID) async
}

extension ConnectionStore: ServerDirectory {}

/// One navigation path per section. A struct with a subscript so `$router.paths[section]` is a writable key path.
struct SectionPaths {
  var overview = NavigationPath()
  var alerts = NavigationPath()
  var estate = NavigationPath()
  var timeline = NavigationPath()
  var settings = NavigationPath()

  subscript(section: AppSection) -> NavigationPath {
    get {
      switch section {
      case .overview: overview
      case .alerts: alerts
      case .estate: estate
      case .timeline: timeline
      case .settings: settings
      }
    }
    set {
      switch section {
      case .overview: overview = newValue
      case .alerts: alerts = newValue
      case .estate: estate = newValue
      case .timeline: timeline = newValue
      case .settings: settings = newValue
      }
    }
  }
}

/// What `RootView` reports.
enum ShellReadiness: Sendable, Equatable {
  /// `ConnectionStore.isLoaded == false`.
  case launching
  /// Loaded, no saved servers: onboarding is showing.
  case onboarding
  /// Loaded, at least one server: the tab shell is mounted.
  case ready
}

/// A route received before it could be delivered.
enum PendingRoute: Sendable {
  /// A connect link; the raw string and origin. Held only until the store has loaded. It may contain claimed
  /// parameters: never logged, never persisted.
  case connect(String, RouteOrigin)
  /// An app route.
  case app(ParsedAppRoute, RouteOrigin)
  /// A `via=glance` app route (marker removed) that arrived before the saved list loaded, so its origin is not
  /// decided yet. Classified, then received, once the list has loaded.
  case glance(ParsedAppRoute)

  var kind: String {
    switch self {
    case .connect: "connect"
    case .app, .glance: "open"
    }
  }
}

/// The router's failure alert. Its text is resolved when it is raised.
struct RouteAlert: Identifiable, Equatable {
  let id: UUID
  let reason: Reason
  /// `route.alert.title`, or the `LinkRejectionText.cause` for a rejected connect link.
  let title: LocalizedStringResource
  /// The route message, or the `LinkRejectionText.fix`.
  let message: LocalizedStringResource
  /// `route.alert`, or `rejection.<LinkRejectionText.id>` when the composition root supplied the text.
  let accessibilityIdentifier: String

  enum Reason: Equatable {
    case route(RouteError)
    case linkRejected(LinkRejection)
    case switchFailed

    /// The case name for `route.failed`'s `error` field.
    var caseName: String {
      switch self {
      case .route(let error): error.caseName
      case .linkRejected: "linkRejected"
      case .switchFailed: "switchFailed"
      }
    }
  }
}

/// A pending "switch server?" question for a route that names a non-active server.
struct SwitchConfirmation: Identifiable {
  let id: UUID
  /// The saved server the route names; its nickname and address are shown.
  let server: SavedServer
  let destination: RouteDestination
  /// The route's normalised path; `onboarding` presents the add-server flow after the switch.
  let routePath: String
  /// The route's origin, for the `route.switch` log entry.
  let origin: RouteOrigin
  let generation: Int
}

/// The transient "Switched to <nickname>" banner.
struct SwitchBannerModel: Identifiable, Equatable {
  let id: UUID
  let nickname: String
}

/// Shell timings that no other module uses.
enum ShellTiming {
  /// How long the "Switched to <nickname>" banner stays: a switch is always visible.
  static let switchBanner: Duration = .seconds(4)
  /// How often a closing alert or confirmation dialog is checked for having left the screen.
  static let dialogPoll: Duration = .milliseconds(50)
  /// How long a route waits for the screen's sheets to close before it is delivered anyway.
  static let presentationCloseLimit: Duration = .seconds(3)
}
