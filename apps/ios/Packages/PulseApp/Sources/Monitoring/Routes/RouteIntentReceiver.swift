import AppShell
import ConnectionStore
import MonitoringCore
import PulseKit
import SwiftUI

/// Takes and applies this section's intent whenever the entry or the session changes.
struct RouteIntentReceiver: ViewModifier {
  let section: AppSection
  let session: MonitoringSession?
  var inbox: MonitoringRouteInbox = .shared
  let apply: @MainActor (RouteIntent, MonitoringSession) -> Void

  /// Re-evaluated on a new entry, or a new session (identity, not only server id).
  private struct Trigger: Equatable {
    let entry: MonitoringRouteInbox.Entry?
    let session: ObjectIdentifier?
  }

  func body(content: Content) -> some View {
    content.onChange(of: Trigger(entry: inbox.pending[section], session: session.map(ObjectIdentifier.init)),
                     initial: true) {
      Self.receive(section: section, session: session, inbox: inbox, apply: apply)
    }
  }

  /// Takes the section's intent for the session's server, if any, and applies it. Returns whether one was applied.
  @discardableResult
  static func receive(section: AppSection, session: MonitoringSession?, inbox: MonitoringRouteInbox,
                      apply: (RouteIntent, MonitoringSession) -> Void) -> Bool {
    guard let session, let intent = inbox.take(section: section, server: session.server.id) else { return false }
    apply(intent, session)
    return true
  }
}

extension View {
  /// Installed by `AlertsRoot`, `EstateRoot` and `TimelineRoot`.
  func monitoringRouteIntents(_ section: AppSection, session: MonitoringSession?,
                              inbox: MonitoringRouteInbox = .shared,
                              apply: @escaping @MainActor (RouteIntent, MonitoringSession) -> Void) -> some View {
    modifier(RouteIntentReceiver(section: section, session: session, inbox: inbox, apply: apply))
  }
}

/// How each section applies its intent. Pure session mutations, so tests can drive them without a view.
@MainActor
enum RouteIntentApplication {
  /// Alerts: replaces the tab and the filters. The `target` alias is resolved now when an alerts value exists;
  /// otherwise the applied filters are returned so the root resolves them on the first value.
  static func applyAlerts(_ intent: RouteIntent, to session: MonitoringSession) -> FacetSelection? {
    guard case .alerts(let tab, let filters) = intent else { return nil }
    session.alertsTab = tab
    if let payload = session.alerts.value {
      session.alertFilters = MonitoringRouteGrammar.resolveTargetAlias(filters, available: hostServiceValues(payload))
      return nil
    }
    session.alertFilters = filters
    return filters
  }

  /// The first alerts value arrived: resolve the deferred alias, unless the operator already changed the filters.
  static func resolveDeferredAlias(_ applied: FacetSelection, in session: MonitoringSession) {
    guard let payload = session.alerts.value, session.alertFilters == applied else { return }
    session.alertFilters = MonitoringRouteGrammar.resolveTargetAlias(applied, available: hostServiceValues(payload))
  }

  /// The host/service facet values present in `payload`.
  static func hostServiceValues(_ payload: AlertsPayload) -> Set<String> {
    Set(AlertFacets.values(payload)[.hostService] ?? [])
  }

  /// Estate: the tab only; search and the findings filter stay as they are.
  static func applyEstate(_ intent: RouteIntent, to session: MonitoringSession) {
    guard case .estate(let tab) = intent else { return }
    session.estateTab = tab
  }

  /// Timeline: the range, live (not paused), and the lane to show. Returns whether the Timeline was paused, so the
  /// root restarts its loaders.
  @discardableResult
  static func applyTimeline(_ intent: RouteIntent, to session: MonitoringSession) -> Bool {
    guard case .timeline(let range, let selected) = intent else { return false }
    let wasPaused = session.timelinePausedAt != nil
    session.timelineRange = range
    session.timelinePausedAt = nil
    session.timelineSelection = selected
    return wasPaused
  }

  /// The host or service lane `selected` names, with its parent host for a service; `nil` when no lane matches.
  static func resolveSelection(_ selected: String, in tree: LaneTree) -> (lane: LaneKey, parent: LaneKey?)? {
    func matches(_ node: LaneNode) -> Bool { node.target.id == selected || node.id.raw == selected }
    for host in tree.hosts {
      if matches(host) { return (host.id, nil) }
      if let service = host.children.first(where: matches) { return (service.id, host.id) }
    }
    return nil
  }
}

/// Opens a Monitoring route as an operator action from inside the app.
@MainActor
enum MonitoringJump {
  /// No-op unless `session` still belongs to the active server.
  static func open(_ route: MonitoringRoute, session: MonitoringSession, store: ConnectionStore, router: Router) {
    open(route, session: session, activeServer: store.active?.id) { path, params in
      router.open(path: path, server: session.server.id, params: params, origin: .inApp(operatorInitiated: true))
    }
  }

  /// The guard and encoding, with the router call injected.
  static func open(_ route: MonitoringRoute, session: MonitoringSession, activeServer: ServerID?,
                   perform: (_ path: String, _ params: [String: String]) -> Void) {
    guard activeServer == session.server.id else { return }
    let (path, params) = MonitoringRouteGrammar.encode(route)
    perform(path, params)
  }

  /// The Firing tab filtered to this target. `hs` is the target's ref, which for a host or service is its
  /// drilldown id.
  static func firing(for key: TargetKey) -> MonitoringRoute {
    .alerts(tab: .firing, filters: FacetSelection(values: [.hostService: [key.id]]))
  }
}
