import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The Alerts section root: a Firing / Catalog / Silences picker bound to the session's tab, then the tab's content.
/// Reads the coordinator from the environment and needs no arguments.
public struct AlertsRoot: View {
  /// Creates the root. Requires `MonitoringCoordinator` and `ConnectionStore` in the environment.
  public init() {}

  public var body: some View {
    SessionReader { session in
      AlertsScreen(session: session)
    }
    // A container element, so the root's identifier does not replace the tab picker's and the lists' own.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("alerts.root")
    .monitoringDestinations()
  }
}

/// The Alerts body for one session. The tab and filters live on the session, so they survive tab switches, pushes,
/// pops and live updates, and reset with a new session.
struct AlertsScreen: View {
  @Bindable var session: MonitoringSession
  @Environment(MonitoringCoordinator.self) private var coordinator
  @State private var showsFacets = false
  /// Filters a route applied before the first alerts value; their `target` alias resolves when the value arrives.
  @State private var aliasPendingFilters: FacetSelection?
  @State private var announcer = LiveAnnouncer(section: .alerts)

  var body: some View {
    VStack(spacing: 0) {
      Picker(selection: $session.alertsTab) {
        ForEach(AlertsTab.allCases, id: \.self) { tab in
          Text(MonitoringStrings.alertsTab(tab)).tag(tab)
        }
      } label: {
        Text(MonitoringStrings.alertsTabsLabel)
      }
      .pickerStyle(.segmented)
      .padding(.horizontal)
      .padding(.vertical, 8)
      .accessibilityIdentifier("alerts.tabs")

      ViewValueGate(store: session.alerts) { payload, receivedAt in
        switch session.alertsTab {
        case .firing:
          FiringTab(payload: payload, receivedAt: receivedAt, session: session, showsFacets: $showsFacets)
        case .catalog:
          CatalogTab(session: session, payload: payload, receivedAt: receivedAt, clock: session.clock)
        case .silences:
          SilencesTab(session: session, payload: payload, receivedAt: receivedAt, clock: session.clock)
        }
      }
      .frame(maxHeight: .infinity, alignment: .top)
      .onChange(of: session.alerts.value, initial: true) { _, new in
        guard let new else { return }
        announcer.observe(Self.observation(new))
      }
    }
    .toolbar {
      if session.alertsTab == .firing {
        // Leading: the chrome uses the principal and trailing positions.
        ToolbarItem(placement: .topBarLeading) {
          FilterButton(count: session.alertFilters.activeCount) { showsFacets = true }
        }
      }
    }
    .sheet(isPresented: $showsFacets) {
      FacetSheet(payload: session.alerts.value, selection: $session.alertFilters)
    }
    .monitoringRouteIntents(.alerts, session: session, inbox: coordinator.inbox) { intent, session in
      aliasPendingFilters = RouteIntentApplication.applyAlerts(intent, to: session)
    }
    .onChange(of: session.alerts.value != nil) { _, hasValue in
      guard hasValue, let applied = aliasPendingFilters else { return }
      aliasPendingFilters = nil
      RouteIntentApplication.resolveDeferredAlias(applied, in: session)
    }
    .task { session.alerts.ensureStarted() }
    .onAppear {
      session.visibleSection = .alerts
      announcer.isOnScreen = true
    }
    .onDisappear { announcer.isOnScreen = false }
  }

  /// The announcer input: the number of firing-state rows and the worst severity among them.
  static func observation(_ payload: AlertsPayload) -> LiveAnnouncer.Observation {
    let firing = FiringList.rows(payload).filter { $0.state.resolved == .firing }
    return .init(firingCount: firing.count, worst: .severity(worstFiringSeverity(firing)))
  }

  /// The worst severity among `alerts`, ranked critical, warning, unknown, info (an unrecognised severity is treated
  /// as more urgent than info). `nil` when `alerts` is empty.
  static func worstFiringSeverity(_ alerts: [ActiveAlert]) -> SeverityKey? {
    let rank: [SeverityKey: Int] = [.critical: 0, .warning: 1, .unknown: 2, .info: 3]
    return alerts.map { SeverityKey.normalise($0.severity) }.min { rank[$0, default: 3] < rank[$1, default: 3] }
  }
}
