import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("LaneEvidence derives contiguous lane segments")
struct LaneEvidenceTests {
  typealias B = TimelineBuilders

  static let web = B.ref("host", "host:web01")
  static let nginx = B.ref("service", "svc:web01/nginx")
  static let window: ClosedRange<Double> = 1000...2000

  static func input(alerts: [AlertHistoryLane]? = [], checks: [CheckEvidence] = [], noData: [ClosedRange<Double>]? = [],
                    suppressed: Bool = false, preCoverage: Bool = false,
                    window: ClosedRange<Double> = window) -> LaneEvidenceInput {
    LaneEvidenceInput(window: window, alerts: alerts, checks: checks, checksNotLoaded: false, noData: noData,
                      preCoverageIsNoData: preCoverage, suppressed: suppressed)
  }

  static func checks(_ results: [(Double, Bool)], fetchedAt: Double = 2000,
                     incidents: [StatusInterval] = []) -> EndpointHistoryPayload {
    EndpointHistoryPayload(
      effectiveStepSeconds: nil, endpoint: "web01/nginx", fetchedAt: B.iso(fetchedAt), incidents: incidents,
      operation: ContractOperation.checkHistory.rawValue, provenance: "gatus", range: .known(.h1),
      results: results.map { EndpointHistoryResult(durationMs: 10, success: $0.1, timestamp: B.iso($0.0)) },
      stale: false, target: nil, unit: "milliseconds")
  }

  static func shape(_ result: LaneEvidenceResult) -> [String] {
    result.segments.map { "\(Int($0.start))-\(Int($0.end)) \($0.status.rawValue)/\($0.cause.rawValue)" }
  }

  static func assertCovers(_ result: LaneEvidenceResult, _ window: ClosedRange<Double> = window,
                           sourceLocation: SourceLocation = #_sourceLocation) {
    let segments = result.segments
    #expect(segments.first?.start == window.lowerBound, sourceLocation: sourceLocation)
    #expect(segments.last?.end == window.upperBound, sourceLocation: sourceLocation)
    for (a, b) in zip(segments, segments.dropFirst()) {
      #expect(a.end == b.start, sourceLocation: sourceLocation)
      #expect(a.status != b.status || a.cause != b.cause || a.alertnames != b.alertnames, "not coalesced",
              sourceLocation: sourceLocation)
    }
    for segment in segments { #expect(segment.start < segment.end, sourceLocation: sourceLocation) }
  }

  @Test("Segments cover the window exactly, contiguous, with alert precedence and names")
  func alertSegments() {
    let lanes = [B.lane("a", alertname: "Disk", severity: "warning", target: Self.web, intervals: [(1100, 1500)]),
                 B.lane("b", alertname: "Down", severity: "critical", target: Self.web, intervals: [(1200, 1300)]),
                 B.lane("c", alertname: "Note", severity: "info", target: Self.web, intervals: [(1400, 1600)])]
    let result = LaneEvidence.segments(Self.input(alerts: lanes))
    Self.assertCovers(result)
    #expect(Self.shape(result) == [
      "1000-1100 ok/ok", "1100-1200 warning/alert", "1200-1300 critical/alert", "1300-1400 warning/alert",
      "1400-1500 warning/alert", "1500-1600 ok/ok", "1600-2000 ok/ok",
    ])
    #expect(result.segments[2].alertnames == ["Disk", "Down"])
    #expect(result.segments[4].alertnames == ["Disk", "Note"])
    #expect(result.segments[5].alertnames == ["Note"])
    #expect(result.partial == nil)
  }

  @Test("An unknown-severity alert ranks as warning")
  func unknownSeverity() {
    let lanes = [B.lane("a", severity: "page", target: Self.web, intervals: [(1100, 1200)])]
    #expect(Self.shape(LaneEvidence.segments(Self.input(alerts: lanes)))
      == ["1000-1100 ok/ok", "1100-1200 warning/alert", "1200-2000 ok/ok"])
  }

  @Test("alerts == nil or noData == nil gives one unknown no-data segment")
  func notReady() {
    for input in [Self.input(alerts: nil), Self.input(noData: nil)] {
      let result = LaneEvidence.segments(input)
      #expect(Self.shape(result) == ["1000-2000 unknown/no-data"])
    }
  }

  @Test("Suppressed quiet time is suppressed, never ok; problems still show")
  func suppressed() {
    let lanes = [B.lane("a", target: Self.web, intervals: [(1100, 1200)])]
    let result = LaneEvidence.segments(Self.input(alerts: lanes, suppressed: true))
    #expect(Self.shape(result) == ["1000-1100 suppressed/suppressed", "1100-1200 critical/alert",
                                   "1200-2000 suppressed/suppressed"])
    #expect(!result.segments.contains { $0.status == .ok })
  }

  @Test("No-data probe spans win over everything")
  func probeWins() {
    let lanes = [B.lane("a", target: Self.web, intervals: [(1100, 1300)])]
    let result = LaneEvidence.segments(Self.input(alerts: lanes, noData: [1000...1200]))
    Self.assertCovers(result)
    // Alert names still split segments under the probe, as on the web.
    #expect(Self.shape(result) == ["1000-1100 unknown/no-data", "1100-1200 unknown/no-data",
                                   "1200-1300 critical/alert", "1300-2000 ok/ok"])
    #expect(result.segments[1].alertnames == ["Alert"])
  }

  @Test("An invalid window gives an empty result")
  func invalidWindow() {
    for window: ClosedRange<Double> in [1000...1000, -Double.infinity...1000, 1000...Double.infinity] {
      let result = LaneEvidence.segments(Self.input(window: window))
      #expect(result == LaneEvidenceResult(segments: [], partial: nil, coverageSince: nil))
    }
  }

  @Test("Check failures are critical, long result gaps read as no data, coverage before results is partial")
  func checks() {
    // Results every 100 s from 1000, failing at 1300, then a 500 s gap (> 3 × median 100).
    let payload = Self.checks([(1000, true), (1100, true), (1200, true), (1300, false), (1400, true),
                               (1900, true)])
    let result = LaneEvidence.segments(Self.input(checks: [.ready(endpoint: "e", payload: payload)]))
    Self.assertCovers(result)
    #expect(Self.shape(result) == ["1000-1300 ok/ok", "1300-1400 critical/check", "1400-1500 ok/ok",
                                   "1500-1900 unknown/no-data", "1900-2000 ok/ok"])
    #expect(result.partial == nil)

    let late = Self.checks([(1500, true), (1600, true)])
    let limited = LaneEvidence.segments(Self.input(checks: [.ready(endpoint: "e", payload: late)]))
    #expect(limited.partial == .coverageLimited)
    #expect(limited.coverageSince == 1500)
  }

  @Test("Domain lanes read time before check coverage as no data")
  func domainPreCoverage() {
    let payload = Self.checks([(1500, true), (1600, true)])
    let input = LaneEvidence.domainInput(endpoints: ["dns:example.com"],
                                         checks: { .ready(endpoint: $0, payload: payload) },
                                         noData: [], window: Self.window)
    #expect(input.alerts == [])
    #expect(input.preCoverageIsNoData)
    // Last result 1600, fetched 2000: 400 s > 3 × the 100 s median, so 1700…2000 is a check gap.
    #expect(Self.shape(LaneEvidence.segments(input))
      == ["1000-1500 unknown/no-data", "1500-1700 ok/ok", "1700-2000 unknown/no-data"])
    let loading = LaneEvidence.domainInput(endpoints: ["dns:example.com"], checks: { .loading(endpoint: $0) },
                                           noData: [], window: Self.window)
    #expect(loading.alerts == nil)
    #expect(LaneEvidence.segments(loading).partial == .loading)
  }

  @Test("Partial reasons follow the web's precedence")
  func partialPrecedence() {
    let payload = Self.checks([(1000, true)])
    let cases: [([CheckEvidence], PartialReason?)] = [
      ([.notLoaded(endpoint: "a")], .notLoaded),
      ([.notLoaded(endpoint: "a"), .loading(endpoint: "b")], .loading),
      ([.loading(endpoint: "a"), .error(endpoint: "b")], .evidenceUnavailable),
      ([.unavailable(endpoint: "a")], .evidenceUnavailable),
      ([.ready(endpoint: "a", payload: payload)], nil),
    ]
    for (checks, expected) in cases {
      #expect(LaneEvidence.segments(Self.input(checks: checks)).partial == expected, "\(checks)")
    }
  }

  @Test("Host and service inputs follow the collapse rules")
  func inputs() throws {
    let overview = OverviewBuilders.snapshot(hosts: [
      OverviewBuilders.host("web01", services: [OverviewBuilders.service("svc:web01/nginx")]),
    ])
    let timeline = B.timeline(targets: [B.target("endpoint", "web01/nginx", parent: Self.nginx)],
                              endpoints: ["web01/nginx"])
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    let host = tree.hosts[0]
    let service = host.children[0]
    let lanes = [B.lane("h", target: Self.web, intervals: [(1100, 1200)]),
                 B.lane("s", target: Self.nginx, intervals: [(1100, 1200)]),
                 B.lane("u", attribution: "unmatched", target: Self.web, intervals: [(1100, 1200)])]
    #expect(LaneEvidence.alertsForLane(lanes, node: host, expanded: false)?.map(\.id) == ["h", "s"])
    #expect(LaneEvidence.alertsForLane(lanes, node: host, expanded: true)?.map(\.id) == ["h"])
    #expect(LaneEvidence.alertsForLane(lanes, node: service, expanded: false)?.map(\.id) == ["s"])
    #expect(LaneEvidence.alertsForLane(nil, node: host, expanded: false) == nil)

    let collapsed = LaneEvidence.input(node: host, expanded: false, alertLanes: lanes,
                                       checks: { .unavailable(endpoint: $0) }, noData: [], window: Self.window)
    #expect(collapsed.checks.isEmpty)
    #expect(collapsed.checksNotLoaded)
    let expanded = LaneEvidence.input(node: host, expanded: true, alertLanes: lanes,
                                      checks: { .unavailable(endpoint: $0) }, noData: [], window: Self.window)
    #expect(!expanded.checksNotLoaded)
    let serviceInput = LaneEvidence.input(node: service, expanded: false, alertLanes: lanes,
                                          checks: { .notLoaded(endpoint: $0) }, noData: [], window: Self.window)
    #expect(serviceInput.checks == [.notLoaded(endpoint: "web01/nginx")])
  }

  @Test("noDataSpans: nil probe → nil; the complement of probe coverage clipped to the window")
  func noDataSpans() {
    #expect(LaneEvidence.noDataSpans(probe: nil, window: Self.window) == nil)
    // Points (milliseconds) at 1000, 1060, 1120, then a gap until 1500; step 60 → tolerance 120.
    let points = [1000.0, 1060, 1120, 1500].map { HistoryPoint(t: $0 * 1000, v: 1) } + [HistoryPoint(t: 1560_000, v: nil)]
    let probe = HistoryPayload(effectiveStepSeconds: 60, fetchedAt: B.iso(1600), queryId: .known(.engineActiveSeries),
                               range: .known(.h1), series: [HistorySeries(labels: [:], points: points)], stale: false,
                               target: nil, unit: .known(.count))
    let spans = LaneEvidence.noDataSpans(probe: probe, window: Self.window)
    #expect(spans == [1240...1500, 1560...2000])
    #expect(LaneEvidence.noDataSpans(probe: probe, window: 1000...1000) == [])
    // Alerts fetched earlier cut the data end.
    #expect(LaneEvidence.noDataSpans(probe: probe, window: Self.window, alertsFetchedAt: B.iso(1550))
      == [1240...1500, 1550...2000])
  }

  @Test("segment(at:) finds the containing segment; t == last.end returns the last")
  func segmentAt() throws {
    let lanes = [B.lane("a", target: Self.web, intervals: [(1100, 1200)])]
    let segments = LaneEvidence.segments(Self.input(alerts: lanes)).segments
    #expect(LaneEvidence.segment(at: 1000, in: segments) == segments[0])
    #expect(LaneEvidence.segment(at: 1100, in: segments) == segments[1])
    #expect(LaneEvidence.segment(at: 1199.5, in: segments) == segments[1])
    #expect(LaneEvidence.segment(at: 2000, in: segments) == segments.last)
    #expect(LaneEvidence.segment(at: 2000.1, in: segments) == nil)
    #expect(LaneEvidence.segment(at: 999, in: segments) == nil)
    #expect(LaneEvidence.segment(at: 1000, in: []) == nil)
  }

  @Test("Every lane of the typical fixtures covers the window exactly")
  func typicalFixtures() throws {
    let overview = try OverviewBuilders.fixture("typical")
    let timeline = try B.fixture(.timeline, "typical", as: TimelinePayload.self)
    let history = try B.fixture(.alertHistory, "typical", as: IntervalHistoryPayload.self)
    let end = try #require(CoreTime.seconds(history.fetchedAt))
    let window = (end - 21_600)...end
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    for node in tree.hosts + tree.hosts.flatMap(\.children) {
      let input = LaneEvidence.input(node: node, expanded: false, alertLanes: history.lanes,
                                     checks: { .notLoaded(endpoint: $0) }, noData: [], window: window)
      Self.assertCovers(LaneEvidence.segments(input), window)
    }
  }
}
