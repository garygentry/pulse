import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// Alert detail for one fingerprint, pushed on any section's stack or opened by an `alert` link. It never pops,
/// dismisses or redirects itself: an alert that is no longer in current data shows the no-longer-active state.
public struct AlertDetailView: View {
  private let fingerprint: String

  /// - Parameter fingerprint: the Alertmanager fingerprint; an unknown one renders the no-longer-active state.
  public init(fingerprint: String) { self.fingerprint = fingerprint }

  public var body: some View {
    SessionReader { session in
      AlertDetailScreen(fingerprint: fingerprint, session: session)
    }
    .pulseChrome()
    .navigationBarTitleDisplayMode(.inline)
    .accessibilityIdentifier("alertDetail.root")
  }
}

/// The sections alert detail can show, in display order.
enum AlertDetailSection: String, CaseIterable, Sendable {
  case identity, acknowledgement, labels, routing, silences, history, related
}

/// What the body renders for a presence.
enum AlertDetailLayout: Equatable {
  /// The alert's sections; `isActive` is false for last-seen content under the no-longer-active banner.
  case sections(ActiveAlert, isActive: Bool, [AlertDetailSection])
  /// Opened by a link with nothing known: the banner and the way to the Firing list.
  case absent
}

/// The alert detail body for one session.
struct AlertDetailScreen: View {
  let fingerprint: String
  let session: MonitoringSession
  @Environment(Router.self) private var router
  @Environment(MonitoringCoordinator.self) private var coordinator

  var body: some View {
    ViewValueGate(store: session.alerts) { payload, receivedAt in
      let model = Self.model(fingerprint: fingerprint, alerts: payload, session: session)
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 24) {
          LastUpdatedText(since: receivedAt)
          PartMarker(state: model.alertsPart, source: MonitoringStrings.sourceAlertmanager, clock: session.clock,
                     identifier: "alertDetail.source")
          switch Self.layout(model) {
          case .sections(let alert, let isActive, let sections):
            if !isActive { NoLongerActiveBanner(onOpenFiring: nil) }
            AlertDetailSections(alert: alert, model: model, sections: sections, session: session,
                                accessory: Self.accessory(isActive: isActive,
                                                          provider: coordinator.alertDetailAccessory))
          case .absent:
            NoLongerActiveBanner(onOpenFiring: openFiringList)
          }
        }
        .padding()
      }
      .background {
        if case .active(let alert) = model.presence, let provider = coordinator.alertDetailAccessory {
          provider.sheetHost(for: alert, server: session.server.id)
        }
      }
      .navigationTitle(Text(verbatim: Self.title(model)))
      .refreshable { await Self.refresh(session: session, model: model) }
    }
    .task {
      session.alerts.ensureStarted()
      session.estate.ensureStarted()
      session.timeline.ensureStarted()
    }
    .monitoringVisibleDetail(.alert(fingerprint: fingerprint), session: session)
  }

  /// The way to the Firing list: the `alerts?tab=firing` route, which pops to the Alerts root.
  private func openFiringList() {
    router.open(path: "alerts", server: session.server.id, params: ["tab": "firing"],
                origin: .inApp(operatorInitiated: true))
  }

  // MARK: Derivations

  /// The accessory provider to consult: the installed one for an active presence, never for last-seen content.
  static func accessory(isActive: Bool,
                        provider: (any AlertDetailAccessoryProvider)?) -> (any AlertDetailAccessoryProvider)? {
    isActive ? provider : nil
  }

  /// The detail model from the current alerts value, the session's estate (unavailable with no value) and the
  /// last-seen memory.
  static func model(fingerprint: String, alerts: AlertsPayload, session: MonitoringSession) -> AlertDetailModel {
    let estate = session.estate.value
    return AlertDetailModel.build(fingerprint: fingerprint, alerts: alerts, alertsPart: PartState(alerts.alertmanager),
                                  estate: estate, estatePart: estatePart(estate),
                                  memory: session.detailMemory.alert(fingerprint))
  }

  /// The estate is current when a value has been applied and unavailable before.
  static func estatePart(_ estate: EstatePayload?) -> PartState {
    estate == nil ? .unavailable(lastGoodAt: nil, message: nil) : .current
  }

  /// The layout for a model's presence.
  static func layout(_ model: AlertDetailModel) -> AlertDetailLayout {
    switch model.presence {
    case .active(let alert): .sections(alert, isActive: true, sections(for: alert, model: model))
    case .noLongerActive(let lastSeen?): .sections(lastSeen, isActive: false, sections(for: lastSeen, model: model))
    case .noLongerActive(nil): .absent
    }
  }

  /// Sections in display order. Silences show only when the alert names any; history only with a lane key.
  static func sections(for alert: ActiveAlert, model: AlertDetailModel) -> [AlertDetailSection] {
    AlertDetailSection.allCases.filter { section in
      switch section {
      case .silences: !alert.silencedBy.isEmpty
      case .history: model.historyKey != nil
      case .identity, .acknowledgement, .labels, .routing, .related: true
      }
    }
  }

  /// The alert name, or "Alert" when unknown or empty.
  static func title(_ model: AlertDetailModel) -> String {
    let name: String? = switch model.presence {
    case .active(let alert): alert.name
    case .noLongerActive(let lastSeen): lastSeen?.name
    }
    guard let name, !name.isEmpty else { return String(localized: MonitoringStrings.alertTitleFallback) }
    return name
  }

  /// The firing-history spec, built from the timeline index's alert-history ranges.
  static func historySpec(_ session: MonitoringSession) -> ChartSpec {
    ChartSpecs.alertHistory(timeline: session.timeline.value)
  }

  /// The history loader pull to refresh restarts, or `nil` when the detail has no history section.
  static func historyToRefresh(session: MonitoringSession, model: AlertDetailModel) -> HistoryLoader? {
    model.historyKey == nil ? nil : session.history(historySpec(session))
  }

  /// Pull to refresh: alerts and estate concurrently, then the history chart when there is one.
  static func refresh(session: MonitoringSession, model: AlertDetailModel) async {
    async let alerts: Void = session.alerts.refresh()
    async let estate: Void = session.estate.refresh()
    _ = await (alerts, estate)
    historyToRefresh(session: session, model: model)?.refresh()
  }
}

/// "No longer active": the status, the web's title and message, and, for an alert opened with nothing known, the
/// button to the Firing list.
private struct NoLongerActiveBanner: View {
  let onOpenFiring: (@MainActor () -> Void)?

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 6) {
        StatusLabel(StatusTables.targetStatus(.known(.unknown)))
        Text(MonitoringStrings.noLongerActive).font(.headline).accessibilityAddTraits(.isHeader)
        Text(MonitoringStrings.noLongerFiringTitle).font(.body.weight(.semibold))
          .fixedSize(horizontal: false, vertical: true)
        Text(MonitoringStrings.noLongerFiringMessage).font(.subheadline).foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("alertDetail.noLongerActive")
      if let onOpenFiring {
        Button { onOpenFiring() } label: { Text(MonitoringStrings.openFiring) }
          .buttonStyle(.bordered)
          .accessibilityIdentifier("alertDetail.noLongerActive.openAlerts")
      }
    }
  }
}
