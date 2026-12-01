import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import SwiftUI

/// The Timeline section root: the pinned toolbar, problem-first host lanes with their services, the Domains group
/// and the alert-history swimlane. Reads the coordinator from the environment and needs no arguments.
public struct TimelineRoot: View {
  @Environment(MonitoringCoordinator.self) private var coordinator

  /// Creates the root. Requires `MonitoringCoordinator`, `ConnectionStore` and `Router` in the environment.
  public init() {}

  public var body: some View {
    Group {
      if let session = coordinator.session {
        // A new server gives a new identity, so expansion, pause controls and pushes start clean.
        TimelineContent(session: session, inbox: coordinator.inbox)
          .id(session.server.id)
      } else {
        StateView.loading
      }
    }
    .monitoringDestinations()
  }
}

/// What the lane tree is derived from.
struct LaneTreeKey: Equatable, Sendable {
  let overview: OverviewSnapshotV2
  let timeline: TimelinePayload
}

/// The derived lane tree plus the service lanes whose checks keep no history.
struct TimelineDerived: Equatable, Sendable {
  let tree: LaneTree
  /// Services with an endpoint the check history does not list.
  let noCheckHistory: Set<LaneKey>

  static func make(_ key: LaneTreeKey) -> TimelineDerived {
    let tree = LaneTree.build(overview: key.overview, timeline: key.timeline)
    let listed = Set(key.timeline.checkHistory.endpoints)
    var missing = Set<LaneKey>()
    for target in key.timeline.targets where target.target.kind.known == .endpoint {
      guard let parent = target.parent, parent.kind.known == .service, !listed.contains(target.target.id) else {
        continue
      }
      missing.insert(LaneKey(parent))
    }
    return TimelineDerived(tree: tree, noCheckHistory: missing)
  }
}

/// What the problem-first host order is computed from.
struct HostOrderInputs: Equatable {
  let tree: LaneTree
  let range: RangeID
  let pausedAt: Date?
  let alerts: IntervalHistoryPayload?
  let window: DateInterval
}

/// What one lane's evidence is derived from; equal keys reuse the cached result.
struct LaneEvidenceKey: Equatable {
  let input: LaneEvidenceInput
}

/// Lane evidence cached per lane, so a render recomputes only lanes whose inputs changed. Not observable.
@MainActor
final class LaneEvidenceCache {
  private var entries: [String: (key: LaneEvidenceKey, value: LaneEvidenceResult)] = [:]

  /// The cached result for `lane` when `key` is unchanged, else a fresh one.
  func value(for lane: String, key: LaneEvidenceKey) -> LaneEvidenceResult {
    if let entry = entries[lane], entry.key == key { return entry.value }
    let value = LaneEvidence.segments(key.input)
    entries[lane] = (key, value)
    return value
  }
}

/// The Timeline for one session.
struct TimelineContent: View {
  @Bindable var session: MonitoringSession
  let inbox: MonitoringRouteInbox
  @Environment(Router.self) private var router
  @Environment(ConnectionStore.self) private var store
  @State private var loaders: TimelineLoaders
  @State private var expanded: Set<LaneKey> = []
  @State private var domainsExpanded = false
  /// An alert opened from a swimlane interval, pushed in place on the Timeline stack.
  @State private var pushed: MonitoringDestination?
  /// The lane a route selected, outlined for a moment after it is scrolled into view.
  @State private var highlightedLane: LaneKey?
  @AccessibilityFocusState private var focusedLane: LaneKey?
  @State private var derivation = HeldDerivation<LaneTreeKey, TimelineDerived>()
  @State private var hostOrder = HostOrderMemo()
  @State private var orderedHosts: (inputs: HostOrderInputs, hosts: [LaneNode])?
  @State private var evidenceCache = LaneEvidenceCache()
  @State private var noDataMemo = DerivationMemo<NoDataKey, [ClosedRange<Double>]?>()
  @State private var rowsMemo = DerivationMemo<RowsKey, [SeverityRow]>()
  /// The live window's end, advanced every minute.
  @State private var now: Date

  init(session: MonitoringSession, inbox: MonitoringRouteInbox) {
    self.session = session
    self.inbox = inbox
    _loaders = State(initialValue: TimelineLoaders(session: session))
    _now = State(initialValue: session.wallClock())
  }

  private var window: DateInterval {
    TimelineWindow(range: session.timelineRange, end: session.timelinePausedAt).interval(now: Self.minute(now))
  }

  private var treeKey: LaneTreeKey? {
    guard let overview = session.overview.value, let timeline = session.timeline.value else { return nil }
    return LaneTreeKey(overview: overview, timeline: timeline)
  }

  /// A route selection becomes showable when the selection or the lane tree changes.
  private struct SelectionTrigger: Equatable {
    let selection: String?
    let tree: LaneTree?
  }

  var body: some View {
    ScrollViewReader { proxy in
      ScrollView {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
          Section {
            content
          } header: {
            TimelineToolbar(session: session, onPause: pause, onResume: resume)
          }
        }
      }
      .refreshable { await refreshAll() }
      .onChange(of: SelectionTrigger(selection: session.timelineSelection, tree: derivation.value?.tree),
                initial: true) {
        showSelection(proxy)
      }
    }
    .monitoringRouteIntents(.timeline, session: session, inbox: inbox) { intent, session in
      if RouteIntentApplication.applyTimeline(intent, to: session) { loaders.resume() }
    }
    .navigationDestination(item: $pushed) { MonitoringDestinationView($0) }
    .task(id: highlightedLane) {
      guard highlightedLane != nil else { return }
      try? await session.sleepClock.sleep(for: MonitoringTiming.selectionHighlight)
      if !Task.isCancelled { highlightedLane = nil }
    }
    .task(id: treeKey) {
      guard let key = treeKey else { return }
      await derivation.derive(key, current: { [session] in
        guard let overview = session.overview.value, let timeline = session.timeline.value else { return nil }
        return LaneTreeKey(overview: overview, timeline: timeline)
      }, compute: { key in
        await Task.detached(priority: .userInitiated) { TimelineDerived.make(key) }.value
      })
    }
    .task {
      session.overview.ensureStarted()
      session.timeline.ensureStarted()
      session.alerts.ensureStarted()
    }
    .task {
      while !Task.isCancelled {
        now = session.wallClock()
        try? await session.sleepClock.sleep(for: MonitoringTiming.timelineNowTick)
      }
    }
    .onChange(of: session.timeline.value != nil, initial: true) { _, loaded in
      if loaded { showSectionLoaders() }
    }
    .onChange(of: hostOrderInputs, initial: true) { _, inputs in
      guard let inputs else { return }
      let hosts = hostOrder.order(tree: inputs.tree, range: inputs.range, pausedAt: inputs.pausedAt,
                                  alertsFetchedAt: inputs.alerts?.fetchedAt, lanes: inputs.alerts?.lanes ?? [],
                                  window: inputs.window)
      orderedHosts = (inputs, hosts)
    }
    .onAppear {
      session.visibleSection = .timeline
      if session.timeline.value != nil { showSectionLoaders() }
    }
    .onDisappear { loaders.leave() }
    // A container element, so the root's identifier does not replace the toolbar's and the lanes' own.
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("timeline.root")
  }

  // MARK: Content

  @ViewBuilder
  private var content: some View {
    if let derived = derivation.value, let timeline = session.timeline.value {
      let tree = derived.tree
      if tree.hosts.isEmpty, tree.domains.isEmpty {
        EmptyListView(kind: .empty(.noLanes), onClearFilters: nil, identifier: "timeline.empty")
      } else {
        lanes(derived, timeline: timeline)
      }
      swimlane(tree)
    } else {
      StateView.loading
        .frame(maxWidth: .infinity, minHeight: 200)
    }
  }

  @ViewBuilder
  private func lanes(_ derived: TimelineDerived, timeline: TimelinePayload) -> some View {
    let window = window
    let noData = noDataSpans(window)
    let hosts = hosts(derived.tree)
    ForEach(Array(hosts.enumerated()), id: \.element.id) { index, host in
      hostLane(host, index: index, derived: derived, window: window, noData: noData)
      if expanded.contains(host.id) {
        ForEach(Array(host.children.enumerated()), id: \.element.id) { childIndex, service in
          serviceLane(service, host: index, index: childIndex, derived: derived, window: window, noData: noData)
        }
      }
    }
    IncompleteMarker(count: timeline.targets.count, cap: ContractLimits.timelineTargets,
                     identifier: "timeline.lanes.incomplete")
      .padding(.horizontal)
    if !derived.tree.domains.isEmpty {
      domainsHeader(derived.tree.domains, window: window, noData: noData)
      if domainsExpanded {
        ForEach(Array(derived.tree.domains.enumerated()), id: \.element.endpoint) { index, domain in
          domainLane(domain, index: index, window: window, noData: noData)
        }
      }
      IncompleteMarker(count: derived.tree.domains.count, cap: ContractLimits.timelineDomains,
                       identifier: "timeline.domains.incomplete")
        .padding(.horizontal)
    }
  }

  private func hostLane(_ host: LaneNode, index: Int, derived: TimelineDerived, window: DateInterval,
                        noData: [ClosedRange<Double>]?) -> some View {
    let isExpanded = expanded.contains(host.id)
    let disclosure = host.children.isEmpty ? nil : LaneDisclosure(
      isExpanded: isExpanded, toggle: { toggle(host.id) }, identifier: "timeline.lane.host.\(index).disclosure")
    return LaneRow(subject: .target(host, LaneTree.destination(host)),
                   evidence: evidence(host, expanded: isExpanded, window: window, noData: noData),
                   window: window, range: session.timelineRange, clock: session.clock, status: host.status, level: 1,
                   disclosure: disclosure, identifier: "timeline.lane.host.\(index)",
                   highlighted: highlightedLane == host.id)
      .accessibilityFocused($focusedLane, equals: host.id)
      .id(host.id)
  }

  private func serviceLane(_ service: LaneNode, host: Int, index: Int, derived: TimelineDerived, window: DateInterval,
                           noData: [ClosedRange<Double>]?) -> some View {
    let available = isAvailable(service)
    return LaneRow(subject: .target(service, LaneTree.destination(service)),
                   evidence: evidence(service, expanded: false, window: window, noData: noData), window: window,
                   range: session.timelineRange, clock: session.clock, status: service.status, level: 2,
                   checkHistoryUnavailable: derived.noCheckHistory.contains(service.id),
                   identifier: "timeline.lane.service.\(host).\(index)",
                   highlighted: highlightedLane == service.id)
      .accessibilityFocused($focusedLane, equals: service.id)
      .id(service.id)
      .onAppear { if available { for endpoint in service.endpoints { loaders.show(checkSpec(endpoint)) } } }
      .onDisappear { for endpoint in service.endpoints { loaders.hide(checkSpec(endpoint)) } }
  }

  private func domainsHeader(_ domains: [TimelineDomain], window: DateInterval,
                             noData: [ClosedRange<Double>]?) -> some View {
    let endpoints = domains.map(\.endpoint)
    let result = evidenceCache.value(for: "domains", key: LaneEvidenceKey(input: LaneEvidence.domainInput(
      endpoints: endpoints, checks: checkEvidence, noData: noData, window: Self.range(window))))
    let disclosure = LaneDisclosure(isExpanded: domainsExpanded, toggle: { domainsExpanded.toggle() },
                                    identifier: "timeline.domains.disclosure")
    return LaneRow(subject: .domainsHeader(count: domains.count), evidence: result, window: window,
                   range: session.timelineRange, clock: session.clock,
                   status: LaneAccessibility.endpointStatus(result), level: 1, disclosure: disclosure,
                   identifier: "timeline.domains")
  }

  private func domainLane(_ domain: TimelineDomain, index: Int, window: DateInterval,
                          noData: [ClosedRange<Double>]?) -> some View {
    let result = evidenceCache.value(for: "domain|\(domain.endpoint)", key: LaneEvidenceKey(
      input: LaneEvidence.domainInput(endpoints: [domain.endpoint], checks: checkEvidence, noData: noData,
                                      window: Self.range(window))))
    return LaneRow(subject: .endpoint(name: domain.domain, endpoint: domain.endpoint), evidence: result,
                   window: window, range: session.timelineRange, clock: session.clock,
                   status: LaneAccessibility.endpointStatus(result), level: 2,
                   identifier: "timeline.lane.domain.\(index)")
      .onAppear { loaders.show(checkSpec(domain.endpoint)) }
      .onDisappear { loaders.hide(checkSpec(domain.endpoint)) }
  }

  @ViewBuilder
  private func swimlane(_ tree: LaneTree) -> some View {
    let loader = loaders.existing(alertSpec)
    VStack(alignment: .leading, spacing: 6) {
      AdaptiveStack {
        Text(MonitoringStrings.timelineAlertHistory)
          .font(.headline)
          .accessibilityAddTraits(.isHeader)
        if loader?.data?.isStale == true {
          StatusLabel(StatusTables.availability(.known(.stale)))
        }
      }
      .padding(.horizontal)
      if let loader, case .failed(let failure) = loader.phase {
        ChartFailureView(failure: failure, loader: loader,
                         title: String(localized: MonitoringStrings.timelineAlertHistory),
                         identifierRoot: "timeline.swimlane", height: 60)
          .padding(.horizontal)
      } else if case .intervals(let payload)? = loader?.data {
        let window = window
        let rows = rowsMemo.value(for: RowsKey(payload: payload, tree: tree, window: window)) {
          SeverityRows.build(lanes: payload, tree: tree, window: window)
        }
        SwimlaneView(rows: rows, tree: tree, window: window, clock: session.clock) { interval in
          open(interval, in: payload)
        }
      } else {
        ProgressView()
          .frame(maxWidth: .infinity, minHeight: 60)
      }
    }
    .padding(.vertical, 12)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(Text(MonitoringStrings.timelineAlertHistory))
    .accessibilityIdentifier("timeline.swimlane")
  }

  // MARK: Derivations

  private var hostOrderInputs: HostOrderInputs? {
    guard let tree = derivation.value?.tree else { return nil }
    return HostOrderInputs(tree: tree, range: session.timelineRange, pausedAt: session.timelinePausedAt,
                           alerts: alertPayload, window: window)
  }

  /// Hosts problem-first in their frozen order; model order until the order has been computed for this tree.
  private func hosts(_ tree: LaneTree) -> [LaneNode] {
    guard let orderedHosts, orderedHosts.inputs.tree == tree else { return tree.hosts }
    return orderedHosts.hosts
  }

  private var alertPayload: IntervalHistoryPayload? {
    if case .intervals(let payload)? = loaders.existing(alertSpec)?.data { return payload }
    return nil
  }

  private func noDataSpans(_ window: DateInterval) -> [ClosedRange<Double>]? {
    let probe: HistoryPayload? = if case .series(let payload)? = loaders.existing(probeSpec)?.data { payload } else { nil }
    let alertsFetchedAt = alertPayload?.fetchedAt
    let range = Self.range(window)
    return noDataMemo.value(for: NoDataKey(probe: probe, alertsFetchedAt: alertsFetchedAt, window: range)) {
      LaneEvidence.noDataSpans(probe: probe, window: range, alertsFetchedAt: alertsFetchedAt)
    }
  }

  /// A host or service lane's evidence, or `nil` when its target does not keep the selected range.
  private func evidence(_ node: LaneNode, expanded: Bool, window: DateInterval,
                        noData: [ClosedRange<Double>]?) -> LaneEvidenceResult? {
    guard isAvailable(node) else { return nil }
    let input = LaneEvidence.input(node: node, expanded: expanded, alertLanes: alertPayload?.lanes,
                                   checks: checkEvidence, noData: noData, window: Self.range(window))
    return evidenceCache.value(for: node.id.raw, key: LaneEvidenceKey(input: input))
  }

  /// A lane with no listed ranges is drawn for any range; otherwise only for a listed one.
  private func isAvailable(_ node: LaneNode) -> Bool {
    node.ranges.isEmpty || node.ranges.contains(session.timelineRange)
  }

  private func checkEvidence(_ endpoint: String) -> CheckEvidence {
    guard session.timeline.value?.checkHistory.endpoints.contains(endpoint) == true else {
      return .unavailable(endpoint: endpoint)
    }
    guard let loader = loaders.existing(checkSpec(endpoint)) else { return .notLoaded(endpoint: endpoint) }
    if case .endpoint(let payload)? = loader.data { return .ready(endpoint: endpoint, payload: payload) }
    switch loader.phase {
    case .failed: return .error(endpoint: endpoint)
    case .omitted: return .unavailable(endpoint: endpoint)
    case .loading: return .loading(endpoint: endpoint)
    case .idle, .loaded: return .notLoaded(endpoint: endpoint)
    }
  }

  // MARK: Loaders

  private var alertSpec: ChartSpec { ChartSpecs.alertHistory(timeline: session.timeline.value) }

  private var probeSpec: ChartSpec {
    let source = ChartSource.estate(query: .engineActiveSeries)
    return ChartSpec(source: source, offeredRanges: HistoryRanges.offered(for: source, timeline: session.timeline.value),
                     defaultRange: nil)
  }

  private func checkSpec(_ endpoint: String) -> ChartSpec {
    let source = ChartSource.checks(endpoint: endpoint)
    return ChartSpec(source: source, offeredRanges: HistoryRanges.offered(for: source, timeline: session.timeline.value),
                     defaultRange: nil)
  }

  /// The alert history and the coverage probe are on screen whenever the Timeline is.
  private func showSectionLoaders() {
    loaders.show(alertSpec)
    loaders.show(probeSpec)
  }

  // MARK: Actions

  private func toggle(_ key: LaneKey) {
    if expanded.contains(key) { expanded.remove(key) } else { expanded.insert(key) }
  }

  private func pause() { TimelineActions.pause(session: session, loaders: loaders) }

  private func resume() { TimelineActions.resume(session: session, loaders: loaders) }

  private func refreshAll() async {
    async let timeline: Void = session.timeline.refresh()
    async let overview: Void = session.overview.refresh()
    _ = await (timeline, overview)
    loaders.refreshOnScreen()
  }

  private func open(_ interval: SwimInterval, in payload: IntervalHistoryPayload) {
    switch IntervalNavigation.target(for: interval, in: payload, alerts: session.alerts.value?.alerts ?? []) {
    case .alertDetail(let fingerprint):
      pushed = .alert(fingerprint: fingerprint)
    case .firing(let selection):
      MonitoringJump.open(.alerts(tab: .firing, filters: selection), session: session, store: store, router: router)
    }
  }

  /// Shows the lane a route selected: expands its host, scrolls to it, moves VoiceOver focus and outlines it, then
  /// clears the selection. Waits while the tree is not known; a selection naming no lane is dropped silently.
  private func showSelection(_ proxy: ScrollViewProxy) {
    guard let selected = session.timelineSelection, let tree = derivation.value?.tree else { return }
    session.timelineSelection = nil
    guard let match = RouteIntentApplication.resolveSelection(selected, in: tree) else { return }
    if let parent = match.parent { expanded.insert(parent) }
    highlightedLane = match.lane
    Task { @MainActor in
      // One turn so an expanded host's services are in the stack before scrolling.
      await Task.yield()
      withAnimation { proxy.scrollTo(match.lane, anchor: .center) }
      focusedLane = match.lane
    }
  }

  // MARK: Helpers

  /// `date` floored to the minute, so the live window and its caches change once a minute.
  static func minute(_ date: Date) -> Date {
    Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
  }

  /// The window as epoch seconds.
  static func range(_ window: DateInterval) -> ClosedRange<Double> {
    window.start.timeIntervalSince1970...window.end.timeIntervalSince1970
  }
}

/// What the no-data spans are derived from.
struct NoDataKey: Equatable {
  let probe: HistoryPayload?
  let alertsFetchedAt: WireTimestamp?
  let window: ClosedRange<Double>
}

/// What the swimlane rows are derived from.
struct RowsKey: Equatable {
  let payload: IntervalHistoryPayload
  let tree: LaneTree
  let window: DateInterval
}
