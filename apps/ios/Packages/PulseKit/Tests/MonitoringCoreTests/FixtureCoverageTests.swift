import Foundation
import PulseKit
import PulseMock
import Testing
@testable import MonitoringCore

/// A fixture family. `nil` for scenarios this harness ignores (error-*, bundle-error, …).
enum ScenarioFamily: String, CaseIterable, Sendable {
  case typical, empty, allOptional, maxSize, unknownEnum, unknownFields

  static func of(_ scenario: String) -> ScenarioFamily? {
    switch scenario {
    case "typical": .typical
    case "empty": .empty
    case "all-optional": .allOptional
    case "unknown-fields": .unknownFields
    case "max-size": .maxSize
    case _ where scenario.hasPrefix("max-size-"): .maxSize
    case _ where scenario.hasPrefix("unknown-enum-"): .unknownEnum
    default: nil
    }
  }
}

/// One parameterised case. `testDescription` is the catalog's `group/scenario (kind)`.
struct CoverageCase: Sendable, CustomTestStringConvertible {
  let entry: FixtureEntry
  let operation: ContractOperation
  let family: ScenarioFamily
  var testDescription: String { entry.description }
}

enum CoverageCases {
  nonisolated static let operations: [ContractOperation] =
    [.overview, .alerts, .estate, .timeline, .estateHistory, .targetHistory, .alertHistory, .checkHistory]

  /// Loaded once. A load failure yields `[]`, which `catalogIsComplete` turns into a failure.
  nonisolated static let all: [CoverageCase] = {
    guard let entries = try? FixtureCatalog.entries() else { return [] }
    return entries.compactMap { entry in
      guard entry.kind.rawValue == "response", entry.expect == .accept,
            let op = ContractOperation(rawValue: entry.operation), operations.contains(op),
            let family = ScenarioFamily.of(entry.scenario) else { return nil }
      return CoverageCase(entry: entry, operation: op, family: family)
    }
  }()
}

@Suite("Every MonitoringCore entry point runs over every accepted response fixture")
struct FixtureCoverageTests {
  /// Every operation has typical, empty, all-optional and a max-size entry; overview, alerts, estate, estate history,
  /// alert history and check history also have an unknown-enum entry. Timeline and target history have none.
  @Test func catalogIsComplete() {
    #expect(!CoverageCases.all.isEmpty)
    let unknownEnumOps: [ContractOperation] =
      [.overview, .alerts, .estate, .estateHistory, .alertHistory, .checkHistory]
    for op in CoverageCases.operations {
      let families = Set(CoverageCases.all.filter { $0.operation == op }.map(\.family))
      for required: ScenarioFamily in [.typical, .empty, .allOptional, .maxSize] {
        #expect(families.contains(required), "\(op.rawValue) has no \(required) fixture")
      }
      if unknownEnumOps.contains(op) {
        #expect(families.contains(.unknownEnum), "\(op.rawValue) has no unknown-enum fixture")
      }
    }
  }

  @Test(arguments: CoverageCases.all)
  func everyEntryPoint(_ c: CoverageCase) throws {
    let data = try ParityInputs.catalog().data(for: c.entry)
    let report = try CoverageDriver.run(c.operation, data)
    #expect(report.calls > 0)
    #expect(report.capsConsistentWithListCompleteness, "a completeness flag disagrees with ListCompleteness")
  }
}

/// What one driver run did.
struct CoverageReport: Sendable {
  var calls: Int = 0
  var capsConsistentWithListCompleteness: Bool = true

  /// Records one entry-point call.
  mutating func called(_ count: Int = 1) { calls += count }

  /// Records a returned completeness flag against the rule for its list.
  mutating func flag(_ returned: Bool, count: Int, cap: Int) {
    if returned != ListCompleteness.mayBeIncomplete(count: count, cap: cap) {
      capsConsistentWithListCompleteness = false
    }
  }
}

/// The typical payloads used where an entry point needs a second payload.
enum CoverageInputs {
  static func typical<T: Decodable>(_ operation: ContractOperation, as type: T.Type,
                                    scenario: String = "typical") throws -> T {
    let catalog = try ParityInputs.catalog()
    let entry = try catalog.entry(operation: operation.rawValue, kind: .response, scenario: scenario)
    return try JSONDecoder().decode(type, from: catalog.data(for: entry))
  }

  /// A 24 h window ending at `fetchedAt` (the timeline default range).
  static func window(endingAt stamp: WireTimestamp) -> DateInterval {
    let end = stamp.date ?? Date(timeIntervalSince1970: 0)
    return DateInterval(start: end.addingTimeInterval(-86_400), end: end)
  }

  static func seconds(_ window: DateInterval) -> ClosedRange<Double> {
    window.start.timeIntervalSince1970...window.end.timeIntervalSince1970
  }
}

/// Calls every MonitoringCore entry point for one decoded fixture.
enum CoverageDriver {
  static func run(_ operation: ContractOperation, _ data: Data) throws -> CoverageReport {
    var report = CoverageReport()
    let decoder = JSONDecoder()
    switch operation {
    case .overview: try overview(decoder.decode(OverviewSnapshotV2.self, from: data), &report)
    case .alerts: try alerts(decoder.decode(AlertsPayload.self, from: data), &report)
    case .estate: try estate(decoder.decode(EstatePayload.self, from: data), &report)
    case .timeline: try timeline(decoder.decode(TimelinePayload.self, from: data), &report)
    case .alertHistory: try alertHistory(decoder.decode(IntervalHistoryPayload.self, from: data), &report)
    case .targetHistory, .estateHistory: try seriesHistory(decoder.decode(HistoryPayload.self, from: data), &report)
    case .checkHistory: try checkHistory(decoder.decode(EndpointHistoryPayload.self, from: data), &report)
    default: Issue.record("no coverage driver for \(operation.rawValue)")
    }
    return report
  }

  // MARK: Overview

  static func overview(_ snapshot: OverviewSnapshotV2, _ report: inout CoverageReport) {
    _ = OverviewSummary.stats(snapshot)
    _ = OverviewSummary.firingCount(snapshot)
    _ = OverviewSummary.worstStatus(snapshot)
    _ = OverviewSummary.health(snapshot)
    report.called(4)
    var groupIDs = Set<String>()
    for groupBy in GroupMode.allCases {
      for sortBy in SortMode.allCases {
        let groups = OverviewGrid.groups(snapshot, groupBy: groupBy, sortBy: sortBy)
        groupIDs.formUnion(groups.map(\.id))
        let reconciled = OverviewPreferencesModel.reconcile(collapsed: ["class:none", "status:ok"], groups: groups)
        #expect(reconciled.isSubset(of: Set(groups.map(\.id))))
        report.called(2)
      }
    }
    _ = OverviewPreferencesModel.validCollapsedIDs(groupIDs.sorted())
    for viewIsLive in [true, false] {
      let strip = FiringStrip.decide(snapshot, viewIsLive: viewIsLive)
      report.flag(strip.mayBeIncomplete, count: FiringStrip.rows(snapshot).count, cap: ContractLimits.overviewAlerts)
      report.called()
    }
    for host in snapshot.hosts {
      _ = EffectiveStatus.of(host.statusEvidence)
      _ = EffectiveStatus.of(host.rollupEvidence)
      _ = OverviewGrid.rollupReason(host)
      _ = PartState(host.statusEvidence.availability)
      report.called(4)
      for service in host.services {
        _ = EffectiveStatus.of(service.statusEvidence)
        _ = PartState(service.statusEvidence.availability)
        report.called(2)
      }
    }
    _ = PartState(snapshot.coverage.availability)
    _ = PartState(snapshot.engine.availability)
    _ = PartState(compat: snapshot.sources.alerts)
    _ = PartState(compat: snapshot.sources.checks)
    _ = PartState(compat: snapshot.sources.metrics)
    let clock = EstateClock(timezone: snapshot.estate.timezone, fallback: snapshot.estate.tzFallback)
    if let generated = snapshot.generatedAt.date { _ = clock.format(generated) }
    report.called(6)
  }

  // MARK: Alerts

  static func alerts(_ payload: AlertsPayload, _ report: inout CoverageReport) throws {
    let estate = try CoverageInputs.typical(.estate, as: EstatePayload.self)
    let rows = FiringList.rows(payload)
    _ = FiringList.heartbeatNames(payload)
    report.flag(FiringList.mayBeIncomplete(payload), count: payload.alerts.count, cap: ContractLimits.alerts)
    report.called(3)

    let values = AlertFacets.values(payload)
    let families = RuleFamilyIndex(payload.rules)
    report.called(2)
    for facet in Facet.allCases {
      guard let first = values[facet]?.first else { continue }
      let selection = FacetSelection(values: [facet: [first]])
      let visible = FiringList.visibleRows(payload, selection: selection)
      #expect(visible.allSatisfy { AlertFacets.matches($0, selection, families: families) })
      report.called(2)
    }
    _ = FiringList.visibleRows(payload, selection: .none)
    report.called()

    let clock = EstateClock.utc
    for headline in [AlertsSourceSummary.firing(payload), AlertsSourceSummary.catalog(payload),
                     AlertsSourceSummary.silences(payload)].compactMap({ $0 }) {
      _ = AlertsSourceSummary.text(headline, clock: clock)
      report.called()
    }
    _ = AlertRows.ruleRows(payload)
    for silence in payload.silences {
      for matcher in silence.matchers { _ = SilenceResolution.matcherExpression(matcher) }
    }
    report.called(2)

    let now = payload.generatedAt.date ?? Date(timeIntervalSince1970: 0)
    let alertsPart = PartState(payload.alertmanager)
    for alert in rows {
      _ = AlertFacets.hostServiceValue(alert.target)
      _ = SilenceResolution.resolve(alert, silences: payload.silences)
      _ = RelatedAlerts.related(to: alert, in: payload.alerts)
      _ = RoutingExplanation.explain(alert: alert, estate: estate, estatePart: .current)
      _ = RoutingTaxonomy.intent(for: alert.severity)
      _ = AlertRows.ageText(startsAt: alert.startsAt, now: now)
      _ = AlertRows.summaryText(alert)
      _ = AlertRows.keyValues(alert)
      _ = AlertDetailModel.build(fingerprint: alert.fingerprint, alerts: payload, alertsPart: alertsPart,
                                 estate: estate, estatePart: .current, memory: nil)
      report.called(9)
    }
  }

  // MARK: Estate

  static func estate(_ payload: EstatePayload, _ report: inout CoverageReport) throws {
    let overview = try CoverageInputs.typical(.overview, as: OverviewSnapshotV2.self)
    let model = payload.estate
    var queries = [""]
    if let name = model.hosts.first?.name { queries.append(name) }
    for query in queries {
      let filtered = EstateSearch.filter(model, query: query)
      let tree = InventoryTree.model(payload, search: query)
      _ = InventoryTree.rows(payload, search: query)
      _ = Relationships.isHidden(search: query, treeIsEmpty: filtered.hosts.isEmpty)
      _ = tree
      report.called(4)
    }
    _ = Relationships.rows(model)
    if let staleness = InventoryTree.staleness(payload.coverage) {
      _ = InventoryTree.label(.covered, staleness: staleness)
    }
    report.called(2)

    let coverage = CoverageModel.make(payload)
    report.flag(coverage.comparisonsMayBeIncomplete, count: payload.declaredVersusScraped.value?.count ?? 0,
                cap: ContractLimits.declaredVersusScraped)
    if let value = payload.coverage.value {
      _ = CoverageModel.classTotals(value)
      for entry in value.covered + value.gaps { _ = CoverageModel.rationaleText(entry) }
    }
    report.called(2)

    let findings = FindingsModel.make(payload, filter: .none)
    report.flag(findings.mayBeIncomplete, count: payload.findings.value?.findings.count ?? 0,
                cap: ContractLimits.findings)
    if let first = payload.findings.value?.findings.first {
      var filter = FindingsFilter.none
      if let severity = first.severity.known { filter = FindingsFilter(severities: [severity], codes: [first.code.rawValue]) }
      _ = FindingsModel.make(payload, filter: filter)
      _ = FindingsModel.location(first)
      _ = FindingsModel.id(first)
      _ = FindingsModel.rank(first.severity)
    }
    report.called(2)

    for host in model.hosts {
      _ = DeclaredFacts.host(host)
      _ = ScrapeHealth.rows(host: host, payload: payload)
      detail(TargetKey(kind: .host, id: host.drilldownId), overview: overview, estate: payload, &report)
      report.called(2)
    }
    for service in model.services {
      _ = DeclaredFacts.service(service)
      detail(TargetKey(kind: .service, id: service.drilldownId), overview: overview, estate: payload, &report)
      report.called()
    }
    for channel in model.channels { _ = CredentialText.display(channel.credential) }
  }

  /// `TargetDetailModel.build` plus its completeness flags.
  static func detail(_ key: TargetKey, overview: OverviewSnapshotV2?, estate: EstatePayload?,
                     _ report: inout CoverageReport) {
    let detail = TargetDetailModel.build(key: key, overview: overview, estate: estate, timeline: nil, memory: nil)
    _ = TargetDetailFacts.estateLive(key: key, estate: estate)
    _ = TargetDetailFacts.alertsFilter(key)
    _ = TargetFacts.capture(key, overview: overview, estate: estate)
    report.flag(detail.signalsMayBeIncomplete, count: overview?.signals.count ?? 0, cap: ContractLimits.signals)
    report.flag(detail.alertsMayBeIncomplete, count: detail.alerts.count, cap: ContractLimits.targetActiveAlerts)
    report.flag(detail.checksMayBeIncomplete, count: detail.checks.count, cap: ContractLimits.targetChecks)
    report.called(4)
  }

  // MARK: Timeline and alert history

  static func timeline(_ payload: TimelinePayload, _ report: inout CoverageReport) throws {
    let overview = try CoverageInputs.typical(.overview, as: OverviewSnapshotV2.self)
    let history = try CoverageInputs.typical(.alertHistory, as: IntervalHistoryPayload.self)
    _ = LaneTree.build(overview: overview, timeline: nil)
    report.called()
    try lanes(tree: LaneTree.build(overview: overview, timeline: payload), timeline: payload, history: history, &report)
    _ = ChartSpecs.alertHistory(timeline: payload)
    _ = HistoryRanges.offered(for: .alerts, timeline: payload)
    report.called(3)
  }

  static func alertHistory(_ payload: IntervalHistoryPayload, _ report: inout CoverageReport) throws {
    let overview = try CoverageInputs.typical(.overview, as: OverviewSnapshotV2.self)
    let timeline = try CoverageInputs.typical(.timeline, as: TimelinePayload.self)
    try lanes(tree: LaneTree.build(overview: overview, timeline: timeline), timeline: timeline, history: payload,
              &report)
    _ = ChartSummary.make(payload, lanes: payload.lanes)
    _ = HistoryRanges.offered(for: .alerts, timeline: timeline)
    _ = ChartSpecs.alertHistory(timeline: timeline)
    report.called(4)
  }

  /// The lane derivations over one tree and one alert history payload.
  static func lanes(tree: LaneTree, timeline: TimelinePayload, history: IntervalHistoryPayload,
                    _ report: inout CoverageReport) throws {
    let alerts = try CoverageInputs.typical(.alerts, as: AlertsPayload.self)
    let window = CoverageInputs.window(endingAt: history.fetchedAt)
    let seconds = CoverageInputs.seconds(window)
    _ = tree.index()
    let ordered = ProblemOrder.apply(tree, lanes: history.lanes, window: window)
    var memo = HostOrderMemo()
    _ = memo.order(tree: tree, range: .h24, pausedAt: nil, alertsFetchedAt: history.fetchedAt, lanes: history.lanes,
                   window: window)
    _ = memo.order(tree: tree, range: .h24, pausedAt: nil, alertsFetchedAt: history.fetchedAt, lanes: history.lanes,
                   window: window)
    report.called(4)

    let noData = LaneEvidence.noDataSpans(probe: nil, window: seconds)
    for host in ordered.hosts {
      _ = LaneTree.destination(host)
      _ = tree.node(for: host.target)
      for expanded in [false, true] {
        let input = LaneEvidence.input(node: host, expanded: expanded, alertLanes: history.lanes,
                                       checks: { .notLoaded(endpoint: $0) }, noData: noData, window: seconds)
        let result = LaneEvidence.segments(input)
        _ = LaneSummary.make(result)
        _ = result.segments.last.map { LaneEvidence.segment(at: $0.end, in: result.segments) }
        report.called(3)
      }
      for service in host.children {
        let input = LaneEvidence.input(node: service, expanded: false, alertLanes: history.lanes,
                                       checks: { .notLoaded(endpoint: $0) }, noData: [], window: seconds)
        _ = LaneSummary.make(LaneEvidence.segments(input))
        report.called(2)
      }
    }
    let endpoints = tree.domains.map(\.endpoint)
    _ = LaneEvidence.segments(LaneEvidence.domainInput(endpoints: endpoints, checks: { .notLoaded(endpoint: $0) },
                                                       noData: noData, window: seconds))
    report.called()

    let rows = SeverityRows.build(lanes: history, tree: tree, window: window)
    report.called()
    for row in rows {
      _ = LaneSummary.make(row)
      #expect(row.subLanes.count <= SeverityRow.maxSubLanes)
      for interval in row.ordered.prefix(64) {
        _ = SeverityRows.describe(interval, tree: tree)
        _ = IntervalNavigation.target(for: interval, in: history, alerts: alerts.alerts)
        _ = IntervalNavigation.target(for: interval, in: history, alerts: [])
        report.called(3)
      }
    }

    for end in [nil, window.end] {
      let timelineWindow = TimelineWindow(range: .h24, end: end)
      _ = timelineWindow.interval(now: window.end)
      _ = timelineWindow.outsideHistory(now: window.end)
      report.called(2)
    }
    for range in RangeID.allCases { _ = TimelineWindow.duration(of: range) }

    for alert in alerts.alerts {
      let model = AlertDetailModel.build(fingerprint: alert.fingerprint, alerts: alerts, alertsPart: .current,
                                         estate: nil, estatePart: .unavailable(lastGoodAt: nil, message: nil),
                                         memory: nil)
      if let key = model.historyKey {
        _ = AlertLaneMatching.lanes(for: key, in: history)
        _ = AlertLaneMatching.ordered(history, for: key)
        report.called(2)
      }
    }
    _ = timeline
  }

  // MARK: Series and check history

  static func seriesHistory(_ payload: HistoryPayload, _ report: inout CoverageReport) throws {
    let timeline = try CoverageInputs.typical(.timeline, as: TimelinePayload.self)
    let data = ChartSeries.make(payload, fallbackLabel: "series")
    _ = ChartSummary.make(payload)
    report.called(2)
    if let first = data.segments.first?.points.first {
      _ = ChartSeries.nearest(data.segments, to: first.t, maxDistance: max(payload.effectiveStepSeconds, 1))
      _ = ChartSeries.formatValue(first.v, unit: payload.unit)
      report.called(2)
    }
    if let target = payload.target, let key = TargetKey(target) {
      let specs = ChartSpecs.forTarget(key, timeline: timeline)
      for spec in specs { _ = HistoryRanges.offered(for: spec.source, timeline: timeline) }
      report.called(1 + specs.count)
    }
    if let query = payload.queryId.known.flatMap({ EstateQueryID(rawValue: $0.rawValue) }) {
      _ = HistoryRanges.offered(for: .estate(query: query), timeline: timeline)
      report.called()
    }
    if let query = payload.queryId.known.flatMap({ TargetQueryID(rawValue: $0.rawValue) }) {
      _ = HistoryRanges.offered(for: .target(drilldownID: payload.target?.id ?? "", query: query), timeline: timeline)
      report.called()
    }
  }

  static func checkHistory(_ payload: EndpointHistoryPayload, _ report: inout CoverageReport) throws {
    let timeline = try CoverageInputs.typical(.timeline, as: TimelinePayload.self)
    let data = ChartSeries.make(payload, fallbackLabel: payload.endpoint)
    _ = ChartSummary.make(payload)
    _ = HistoryRanges.offered(for: .checks(endpoint: payload.endpoint), timeline: timeline)
    report.called(3)
    if let first = data.segments.first?.points.first {
      _ = ChartSeries.nearest(data.segments, to: first.t, maxDistance: 60)
      report.called()
    }
    // A check lane over this payload's evidence.
    let window = CoverageInputs.seconds(CoverageInputs.window(endingAt: payload.fetchedAt))
    _ = LaneEvidence.segments(LaneEvidence.domainInput(
      endpoints: [payload.endpoint], checks: { .ready(endpoint: $0, payload: payload) }, noData: [], window: window))
    report.called()
  }
}
