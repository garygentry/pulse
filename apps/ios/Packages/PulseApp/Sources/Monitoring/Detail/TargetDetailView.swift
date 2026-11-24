import AppShell
import ConnectionStore
import MonitoringCore
import PulseKit
import SwiftUI

/// Target detail for a host or service, pushed from Overview, Estate, Timeline, alert detail and the `target` route.
/// Public so later features can host it. It never pops or redirects itself on a live update: a target that leaves
/// the current data keeps its last-seen content under a "Not in the current estate" banner.
public struct TargetDetailView: View {
  private let key: TargetKey

  /// - Parameter key: the host or service; an unknown one renders the not-in-estate state.
  public init(key: TargetKey) { self.key = key }

  public var body: some View {
    SessionReader { session in
      TargetDetailContent(key: key, session: session)
    }
    .pulseChrome()
    .navigationBarTitleDisplayMode(.inline)
    // A container element, so the root's identifier does not replace the sections' and the absent state's own.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("targetDetail.root")
  }
}

/// The collapsible sections, in display order.
enum TargetDetailSection: String, CaseIterable, Sendable {
  case status, signals, alerts, checks, facts, artifacts, services, charts, links
}

/// What target detail renders for the current values.
enum TargetDetailState: Equatable {
  /// Overview or estate has no value yet; presence is not decided before both exist.
  case loading
  /// Sections from current data, or from memory (`lastSeen` non-nil) under the not-in-estate banner.
  case content(TargetDetailModel, lastSeen: TargetFacts?)
  /// Nothing is known about the target: the not-in-estate state with the way back to Estate.
  case absent
}

/// Which sections show for a target kind and model.
struct TargetDetailLayout: Equatable {
  let sections: [TargetDetailSection]
  /// A service links to its host in the facts section; a host never does.
  let showsHostLink: Bool
}

/// The target detail body for one session. The model is rebuilt from the current values on every render.
struct TargetDetailContent: View {
  let key: TargetKey
  let session: MonitoringSession
  @Environment(Router.self) private var router
  @Environment(ConnectionStore.self) private var store
  @Environment(\.dismiss) private var dismiss
  @State private var collapsed: Set<TargetDetailSection> = []
  @State private var visibleLoaders: [String: HistoryLoader] = [:]

  var body: some View {
    let state = Self.state(key: key, overview: session.overview.value, estate: session.estate.value,
                           timeline: session.timeline.value, memory: session.detailMemory.target(key))
    Group {
      switch state {
      case .loading:
        StateView.loading
      case .absent:
        absentView
      case .content(let model, let lastSeen):
        content(model, lastSeen: lastSeen)
      }
    }
    .navigationTitle(Self.titleText(Self.title(state, key: key, overview: session.overview.value,
                                               estate: session.estate.value), kind: key.kind))
    .task {
      session.overview.ensureStarted()
      session.estate.ensureStarted()
      session.timeline.ensureStarted()
      session.alerts.ensureStarted()
    }
    .monitoringVisibleDetail(.target(key), session: session)
  }

  // MARK: Content

  private func content(_ model: TargetDetailModel, lastSeen: TargetFacts?) -> some View {
    let facts = Self.facts(key: key, model: model, overview: session.overview.value, estate: session.estate.value)
    let layout = Self.layout(key: key, model: model)
    let charts = model.charts.filter { session.history($0).phase != .omitted }
    let sections = layout.sections.filter { $0 != .charts || !charts.isEmpty }
    return ScrollView {
      LazyVStack(alignment: .leading, spacing: 16) {
        if lastSeen != nil { LastSeenBanner() }
        ForEach(sections, id: \.self) { section in
          DisclosureGroup(isExpanded: binding(for: section)) {
            TargetDetailSectionContent(
              section: section, key: key, model: model, facts: facts, charts: charts,
              showsHostLink: layout.showsHostLink, isLastSeen: lastSeen != nil, session: session,
              onShowInAlerts: showInAlerts,
              onChartAppear: { spec in visibleLoaders[spec.id] = session.history(spec) },
              onChartDisappear: { spec in visibleLoaders[spec.id] = nil })
            .padding(.top, 8)
          } label: {
            Text(Self.header(section, isLastSeen: lastSeen != nil))
              .font(.headline)
              .accessibilityAddTraits(.isHeader)
              .accessibilityIdentifier("targetDetail.section.\(section.rawValue)")
          }
        }
      }
      .padding()
    }
    .refreshable { await refresh() }
  }

  private var absentView: some View {
    ContentUnavailableView {
      // The identifier sits on the title: on the view itself it merges into the detail root's element.
      Label { Text(MonitoringStrings.targetNotInEstate) } icon: { Image(systemName: "questionmark.circle") }
        .accessibilityIdentifier("targetDetail.notInEstate")
    } description: {
      Text(MonitoringStrings.targetNotInEstateDetail)
    } actions: {
      Button { dismiss() } label: { Text(MonitoringStrings.targetShowEstate) }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("targetDetail.showEstate")
    }
    .accessibilityElement(children: .contain)
  }

  private func binding(for section: TargetDetailSection) -> Binding<Bool> {
    Binding(get: { !collapsed.contains(section) },
            set: { expanded in
              if expanded { collapsed.remove(section) } else { collapsed.insert(section) }
            })
  }

  /// The Firing list filtered to this target, through the `alerts` route; a no-op once the server changed.
  private func showInAlerts() {
    MonitoringJump.open(MonitoringJump.firing(for: key), session: session, store: store, router: router)
  }

  /// Pull to refresh: overview, estate and timeline concurrently, then every chart on screen.
  private func refresh() async {
    async let overview: Void = session.overview.refresh()
    async let estate: Void = session.estate.refresh()
    async let timeline: Void = session.timeline.refresh()
    _ = await (overview, estate, timeline)
    for loader in visibleLoaders.values { loader.refresh() }
  }

  // MARK: Derivations

  /// Loading until both overview and estate have a value; then present, last seen, or absent.
  static func state(key: TargetKey, overview: OverviewSnapshotV2?, estate: EstatePayload?,
                    timeline: TimelinePayload?, memory: TargetFacts?) -> TargetDetailState {
    guard overview != nil, estate != nil else { return .loading }
    let model = TargetDetailModel.build(key: key, overview: overview, estate: estate, timeline: timeline,
                                        memory: memory)
    switch model.presence {
    case .present: return .content(model, lastSeen: nil)
    case .notInEstate(let facts?): return .content(model, lastSeen: facts)
    case .notInEstate(nil): return .absent
    }
  }

  /// Sections in display order: services only for a host, charts and links only when there are any.
  static func layout(key: TargetKey, model: TargetDetailModel) -> TargetDetailLayout {
    let sections = TargetDetailSection.allCases.filter { section in
      switch section {
      case .services: key.kind == .host
      case .charts: !model.charts.isEmpty
      case .links: !model.links.isEmpty
      case .status, .signals, .alerts, .checks, .facts, .artifacts: true
      }
    }
    return TargetDetailLayout(sections: sections, showsHostLink: key.kind == .service && model.parent != nil)
  }

  /// The remembered facts when the target is not in current data, else the facts captured from current values.
  static func facts(key: TargetKey, model: TargetDetailModel, overview: OverviewSnapshotV2?,
                    estate: EstatePayload?) -> TargetFacts? {
    model.facts ?? TargetFacts.capture(key, overview: overview, estate: estate)
  }

  /// The service a check row opens: its owner when that is another service; `nil` keeps the row plain text.
  static func checkDestination(_ row: CheckRow, key: TargetKey) -> TargetKey? {
    guard let owner = row.owner, owner != key, owner.kind == .service else { return nil }
    return owner
  }

  /// The `alerts` route parameters for the Firing tab filtered to this target's host/service value.
  static func showInAlertsParams(_ key: TargetKey) -> [String: String] {
    MonitoringRouteGrammar.encode(MonitoringJump.firing(for: key)).params
  }

  /// A section header, suffixed "(last seen)" for remembered content.
  static func header(_ section: TargetDetailSection, isLastSeen: Bool) -> LocalizedStringResource {
    let base = MonitoringStrings.targetDetailSection(section)
    return isLastSeen ? MonitoringStrings.targetDetailLastSeenHeader(String(localized: base)) : base
  }

  /// The target's name, or "Target" before anything is known.
  /// The title text. A target name is often a DNS name, so it is spoken after its kind ("Host host-001…").
  static func titleText(_ title: String, kind: TargetKey.Kind) -> Text {
    let kindWord = String(localized: MonitoringStrings.targetFactTerm(kind == .host ? .host : .service))
    return Text(verbatim: title).accessibilityLabel(Text(verbatim: "\(kindWord) \(title)"))
  }

  static func title(_ state: TargetDetailState, key: TargetKey, overview: OverviewSnapshotV2?,
                    estate: EstatePayload?) -> String {
    guard case .content(let model, _) = state,
          let name = facts(key: key, model: model, overview: overview, estate: estate)?.name, !name.isEmpty
    else { return String(localized: MonitoringStrings.targetDetailTitleFallback) }
    return name
  }
}

/// "Not in the current estate" with its explanation, above last-seen sections.
private struct LastSeenBanner: View {
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      StatusLabel(Self.presentation)
      Text(MonitoringStrings.targetNotInEstateDetail).font(.subheadline).foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier("targetDetail.notInEstate")
  }

  /// The neutral unknown status, relabelled.
  static var presentation: StatusPresentation {
    let base = StatusTables.targetStatus(.known(.unknown))
    return StatusPresentation(tone: base.tone, label: MonitoringStrings.targetNotInEstate, symbol: base.symbol,
                              variant: base.variant)
  }
}
