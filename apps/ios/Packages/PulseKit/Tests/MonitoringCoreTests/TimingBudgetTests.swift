import Foundation
import PulseKit
import PulseMock
import Testing
@testable import MonitoringCore

/// One timed derivation and its budget.
struct TimingStep {
  let name: String
  let budget: Duration
  let run: () -> Void
}

/// The timed steps per operation, built over a decoded max-size fixture (paired with other max-size fixtures where an
/// entry point needs a second payload).
enum TimingSteps {
  static func steps(for operation: ContractOperation, _ data: Data) throws -> [TimingStep] {
    let decoder = JSONDecoder()
    switch operation {
    case .targetHistory, .estateHistory:
      let payload = try decoder.decode(HistoryPayload.self, from: data)
      return [chartPair { (ChartSeries.make(payload, fallbackLabel: "series"), ChartSummary.make(payload)) }]
    case .alertHistory:
      return try laneSteps(decoder.decode(IntervalHistoryPayload.self, from: data))
    case .timeline:
      let timeline = try decoder.decode(TimelinePayload.self, from: data)
      let overview = try CoverageInputs.typical(.overview, as: OverviewSnapshotV2.self, scenario: "max-size")
      return [step("LaneTree.build", .milliseconds(50)) { _ = LaneTree.build(overview: overview, timeline: timeline) }]
    case .overview:
      return try overviewSteps(decoder.decode(OverviewSnapshotV2.self, from: data))
    case .alerts:
      return try alertsSteps(decoder.decode(AlertsPayload.self, from: data))
    case .estate:
      return try estateSteps(decoder.decode(EstatePayload.self, from: data))
    default:
      return []
    }
  }

  private static func step(_ name: String, _ budget: Duration, _ run: @escaping () -> Void) -> TimingStep {
    TimingStep(name: name, budget: budget, run: run)
  }

  /// `ChartSeries.make` + `ChartSummary.make` together, under 500 ms.
  private static func chartPair<T>(_ run: @escaping () -> T) -> TimingStep {
    step("ChartSeries.make + ChartSummary.make", .milliseconds(500)) { _ = run() }
  }

  /// Each lane derivation separately, over the max-size overview and timeline tree.
  private static func laneSteps(_ history: IntervalHistoryPayload) throws -> [TimingStep] {
    let overview = try CoverageInputs.typical(.overview, as: OverviewSnapshotV2.self, scenario: "max-size")
    let timeline = try CoverageInputs.typical(.timeline, as: TimelinePayload.self, scenario: "max-size")
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    let window = CoverageInputs.window(endingAt: history.fetchedAt)
    let seconds = CoverageInputs.seconds(window)
    let nodes = tree.hosts + tree.hosts.flatMap(\.children)
    return [
      step("LaneTree.build", .milliseconds(50)) { _ = LaneTree.build(overview: overview, timeline: timeline) },
      step("ProblemOrder.apply", .milliseconds(100)) {
        _ = ProblemOrder.apply(tree, lanes: history.lanes, window: window)
      },
      step("SeverityRows.build", .milliseconds(200)) {
        _ = SeverityRows.build(lanes: history, tree: tree, window: window)
      },
      step("LaneEvidence.segments over \(nodes.count) lanes", .milliseconds(500)) {
        for node in nodes {
          let input = LaneEvidence.input(node: node, expanded: false, alertLanes: history.lanes,
                                         checks: { .notLoaded(endpoint: $0) }, noData: [], window: seconds)
          _ = LaneEvidence.segments(input)
        }
      },
    ]
  }

  /// The overview functions, each under 50 ms.
  private static func overviewSteps(_ snapshot: OverviewSnapshotV2) throws -> [TimingStep] {
    let fifty = Duration.milliseconds(50)
    var steps = [
      step("OverviewSummary.stats", fifty) { _ = OverviewSummary.stats(snapshot) },
      step("OverviewSummary.health", fifty) { _ = OverviewSummary.health(snapshot) },
      step("OverviewSummary.worstStatus", fifty) { _ = OverviewSummary.worstStatus(snapshot) },
      step("FiringStrip.decide", fifty) { _ = FiringStrip.decide(snapshot, viewIsLive: true) },
    ]
    for groupBy in GroupMode.allCases {
      for sortBy in SortMode.allCases {
        steps.append(step("OverviewGrid.groups(\(groupBy), \(sortBy))", fifty) {
          _ = OverviewGrid.groups(snapshot, groupBy: groupBy, sortBy: sortBy)
        })
      }
    }
    let groups = OverviewGrid.groups(snapshot, groupBy: .class, sortBy: .status)
    let collapsed = Set(groups.map(\.id))
    steps.append(step("OverviewPreferencesModel.reconcile", fifty) {
      _ = OverviewPreferencesModel.reconcile(collapsed: collapsed, groups: groups)
    })
    let estate = try CoverageInputs.typical(.estate, as: EstatePayload.self, scenario: "max-size")
    if let host = snapshot.hosts.last {
      let key = TargetKey(kind: .host, id: host.drilldownId)
      steps.append(step("TargetDetailModel.build", fifty) {
        _ = TargetDetailModel.build(key: key, overview: snapshot, estate: estate, timeline: nil, memory: nil)
      })
    }
    return steps
  }

  /// The alerts functions, each under 50 ms.
  private static func alertsSteps(_ payload: AlertsPayload) throws -> [TimingStep] {
    let fifty = Duration.milliseconds(50)
    let estate = try CoverageInputs.typical(.estate, as: EstatePayload.self, scenario: "max-size")
    let values = AlertFacets.values(payload)
    var selection = FacetSelection.none
    for facet in Facet.allCases { if let first = values[facet]?.first { selection.toggle(first, in: facet) } }
    let singleFacet = values[.severity]?.first.map { FacetSelection(values: [.severity: [$0]]) } ?? .none
    var steps = [
      step("FiringList.rows", fifty) { _ = FiringList.rows(payload) },
      step("FiringList.heartbeatNames", fifty) { _ = FiringList.heartbeatNames(payload) },
      step("AlertFacets.values", fifty) { _ = AlertFacets.values(payload) },
      step("RuleFamilyIndex.init", fifty) { _ = RuleFamilyIndex(payload.rules) },
      step("FiringList.visibleRows (one facet)", fifty) { _ = FiringList.visibleRows(payload, selection: singleFacet) },
      step("FiringList.visibleRows (all facets)", fifty) { _ = FiringList.visibleRows(payload, selection: selection) },
      step("AlertRows.ruleRows", fifty) { _ = AlertRows.ruleRows(payload) },
    ]
    let subject = payload.alerts.max { $0.silencedBy.count < $1.silencedBy.count }
    if let alert = subject {
      steps += [
        step("SilenceResolution.resolve", fifty) { _ = SilenceResolution.resolve(alert, silences: payload.silences) },
        step("RelatedAlerts.related", fifty) { _ = RelatedAlerts.related(to: alert, in: payload.alerts) },
        step("RoutingExplanation.explain", fifty) {
          _ = RoutingExplanation.explain(alert: alert, estate: estate, estatePart: .current)
        },
        step("AlertDetailModel.build", fifty) {
          _ = AlertDetailModel.build(fingerprint: alert.fingerprint, alerts: payload, alertsPart: .current,
                                     estate: estate, estatePart: .current, memory: nil)
        },
      ]
    }
    return steps
  }

  /// The estate rows of the derivation budget table.
  private static func estateSteps(_ payload: EstatePayload) throws -> [TimingStep] {
    let overview = try CoverageInputs.typical(.overview, as: OverviewSnapshotV2.self, scenario: "max-size")
    let query = payload.estate.hosts.first?.name ?? "web"
    var steps = [
      step("EstateSearch.filter", .milliseconds(50)) { _ = EstateSearch.filter(payload.estate, query: query) },
      step("InventoryTree.model", .milliseconds(100)) { _ = InventoryTree.model(payload, search: "") },
      step("CoverageModel.make", .milliseconds(50)) { _ = CoverageModel.make(payload) },
      step("FindingsModel.make", .milliseconds(20)) { _ = FindingsModel.make(payload, filter: .none) },
    ]
    if let host = payload.estate.hosts.last {
      let key = TargetKey(kind: .host, id: host.drilldownId)
      steps.append(step("TargetDetailModel.build", .milliseconds(50)) {
        _ = TargetDetailModel.build(key: key, overview: overview, estate: payload, timeline: nil, memory: nil)
      })
    }
    return steps
  }
}

@Suite("MonitoringCore derivations meet their timing budgets on max-size fixtures")
struct TimingBudgetTests {
  nonisolated static let timedOperations: [ContractOperation] = [.targetHistory, .estateHistory, .alertHistory, .timeline]
  nonisolated static let timedScenarios: Set<String> = ["max-size-points", "max-size-series", "max-size-lanes", "max-size"]

  nonisolated static let derivationCases: [CoverageCase] = CoverageCases.all.filter {
    timedOperations.contains($0.operation) && timedScenarios.contains($0.entry.scenario)
  }

  nonisolated static let contentCases: [CoverageCase] = CoverageCases.all.filter {
    [.overview, .alerts, .estate].contains($0.operation) && $0.entry.scenario == "max-size"
  }

  /// One warm-up, then the median of 5 runs.
  static func measure(_ c: CoverageCase) throws {
    let data = try ParityInputs.catalog().data(for: c.entry)
    let steps = try TimingSteps.steps(for: c.operation, data)
    #expect(!steps.isEmpty, "\(c.entry) has no timed steps")
    let clock = ContinuousClock()
    for step in steps {
      step.run()
      let runs = (0..<5).map { _ in clock.measure { step.run() } }
      let median = runs.sorted()[2]
      #expect(median < step.budget, "\(c.entry) \(step.name) took \(median), budget \(step.budget)")
    }
  }

  @Test(arguments: derivationCases)
  func derivationBudgets(_ c: CoverageCase) throws { try Self.measure(c) }

  @Test(arguments: contentCases)
  func contentBudgets(_ c: CoverageCase) throws { try Self.measure(c) }

  /// The estate steps over the max-size estate with the 100-host / 300-service cap filled. The max-size fixture
  /// declares no hosts, so each host and service is a renamed copy of the typical estate's first host and service.
  @Test func estateBudgetsAtHostCap() throws {
    let catalog = try ParityInputs.catalog()
    func object(_ scenario: String) throws -> [String: Any] {
      let entry = try catalog.entry(operation: ContractOperation.estate.rawValue, kind: .response, scenario: scenario)
      return try #require(try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any])
    }
    func renamed(_ value: [String: Any], _ pairs: [(String, String)]) throws -> Any {
      var text = String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.withoutEscapingSlashes]),
                        as: UTF8.self)
      for (from, to) in pairs { text = text.replacingOccurrences(of: from, with: to) }
      return try JSONSerialization.jsonObject(with: Data(text.utf8))
    }
    let typical = try #require(try object("typical")["estate"] as? [String: Any])
    let host = try #require((typical["hosts"] as? [[String: Any]])?.first)
    let service = try #require((typical["services"] as? [[String: Any]])?.first)
    var body = try object("max-size")
    var estate = try #require(body["estate"] as? [String: Any])
    var hosts: [Any] = []
    var services: [Any] = []
    for h in 1...100 {
      let name = String(format: "host-%03d.example.net", h)
      hosts.append(try renamed(host, [("host-001.example.net", name)]))
      for s in 1...3 {
        services.append(try renamed(service, [("host-001.example.net", name),
                                              ("svc-001", String(format: "svc-%03d", (h - 1) * 3 + s))]))
      }
    }
    estate["hosts"] = hosts
    estate["services"] = services
    body["estate"] = estate
    let data = try JSONSerialization.data(withJSONObject: body)
    let payload = try JSONDecoder().decode(EstatePayload.self, from: data)
    #expect(payload.estate.hosts.count == 100)
    #expect(payload.estate.services.count == 300)
    #expect(InventoryTree.model(payload, search: "").visibleHosts == 100)

    let clock = ContinuousClock()
    for step in try TimingSteps.steps(for: .estate, data) {
      step.run()
      let median = (0..<5).map { _ in clock.measure { step.run() } }.sorted()[2]
      #expect(median < step.budget, "estate at host cap: \(step.name) took \(median), budget \(step.budget)")
    }
  }

  @Test func timingCasesPresent() {
    for op in Self.timedOperations {
      #expect(Self.derivationCases.contains { $0.operation == op }, "no timed case for \(op.rawValue)")
    }
    for op: ContractOperation in [.overview, .alerts, .estate] {
      #expect(Self.contentCases.contains { $0.operation == op }, "no max-size case for \(op.rawValue)")
    }
  }
}
