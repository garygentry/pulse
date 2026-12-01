import AppShell
import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

/// Builders for synthetic lane evidence: epoch seconds, a 24-hour window starting at `base`.
private enum Lanes {
  static let base = 1_772_366_400.0
  static let window = base...(base + 86_400)
  static let clock = EstateClock(timezone: "America/Chicago", fallback: false)

  static func iso(_ t: Double) -> String { Date(timeIntervalSince1970: t).formatted(Date.ISO8601FormatStyle()) }

  static func lane(_ id: String, alertname: String = "DiskFull", severity: String = "critical",
                   intervals: [(Double, Double)]) -> AlertHistoryLane {
    AlertHistoryLane(alertname: alertname, attribution: OpenEnum(rawValue: "matched"), id: id,
                     intervals: intervals.map {
                       StatusInterval(end: iso($0.1), provenance: .known(.vmalert), start: iso($0.0),
                                      state: .known(.firing))
                     },
                     labels: LaneLabels(alertname: alertname, host: nil, instance: nil, service: nil,
                                        severity: severity),
                     provenance: "vmalert", severity: OpenEnum(rawValue: severity), target: nil)
  }

  static func evidence(alerts: [AlertHistoryLane]? = [], noData: [ClosedRange<Double>]? = [],
                       suppressed: Bool = false) -> LaneEvidenceResult {
    LaneEvidence.segments(LaneEvidenceInput(window: window, alerts: alerts, checks: [], checksNotLoaded: false,
                                            noData: noData, preCoverageIsNoData: false, suppressed: suppressed))
  }

  static func time(_ t: Double) -> String { clock.format(Date(timeIntervalSince1970: t)) }
}

@MainActor
@Suite("Lane accessibility")
struct LaneAccessibilityTests {
  private let endpoint = LaneSubject.endpoint(name: "example.com", endpoint: "dns-example")

  @Test func labelNamesLaneAndStatus() {
    #expect(LaneAccessibility.label(subject: endpoint, status: .critical) == "example.com, Critical")
    #expect(LaneAccessibility.label(subject: endpoint, status: .ok, partial: true) == "example.com, OK, partial evidence")
  }

  @Test func labelUsesTheTargetLaneName() throws {
    let tree = LaneTree.build(overview: try TestPayloads.overview(), timeline: try TestPayloads.timeline())
    let host = try #require(tree.hosts.first)
    let subject = LaneSubject.target(host, LaneTree.destination(host))
    let status = LaneAccessibility.statusText(host.status)
    #expect(LaneAccessibility.label(subject: subject, status: host.status) == "\(host.label), \(status)")
  }

  @Test func allOkSummary() {
    let evidence = Lanes.evidence()
    #expect(evidence.segments.map(\.status) == [.ok])
    #expect(LaneAccessibility.summary(evidence, range: .h24, clock: Lanes.clock) == "No problems in the last 24 hours")
    #expect(LaneAccessibility.summary(evidence, range: .h1, clock: Lanes.clock) == "No problems in the last 1 hour")
  }

  @Test func summaryListsIntervalsInEstateTime() {
    let s = Lanes.base + 3_600
    let evidence = Lanes.evidence(alerts: [Lanes.lane("a", intervals: [(s, s + 600)])])
    let expected = "Critical \(Lanes.time(s)) to \(Lanes.time(s + 600))"
    #expect(LaneAccessibility.summary(evidence, range: .h24, clock: Lanes.clock) == expected)
  }

  @Test func summaryCapsAtTenThenAndMore() {
    let intervals = (0..<12).map { i in (Lanes.base + Double(i) * 3_600, Lanes.base + Double(i) * 3_600 + 600) }
    let evidence = Lanes.evidence(alerts: [Lanes.lane("a", intervals: intervals)])
    let summary = LaneAccessibility.summary(evidence, range: .h24, clock: Lanes.clock)
    let parts = summary.components(separatedBy: ", ")
    #expect(parts.count == 11)
    #expect(parts.prefix(10).allSatisfy { $0.hasPrefix("Critical ") })
    #expect(parts.last == "and 2 more")
  }

  @Test func summaryReadsUnknownAsNoData() {
    let evidence = Lanes.evidence(noData: nil)
    let summary = LaneAccessibility.summary(evidence, range: .h24, clock: Lanes.clock)
    #expect(summary == "no data \(Lanes.time(Lanes.window.lowerBound)) to \(Lanes.time(Lanes.window.upperBound))")
  }

  @Test func stepTextFormatsInEstateTime() throws {
    let s = Lanes.base + 7_200
    let evidence = Lanes.evidence(alerts: [Lanes.lane("a", intervals: [(s, s + 900)])])
    let critical = try #require(evidence.segments.first { $0.status == .critical })
    #expect(LaneAccessibility.stepText(critical, clock: Lanes.clock)
      == "Critical from \(Lanes.time(s)) to \(Lanes.time(s + 900)): DiskFull")
    let ok = try #require(evidence.segments.first { $0.status == .ok })
    #expect(LaneAccessibility.stepText(ok, clock: Lanes.clock)
      == "OK from \(Lanes.time(ok.start)) to \(Lanes.time(ok.end))")
    let noData = try #require(Lanes.evidence(noData: nil).segments.first)
    #expect(LaneAccessibility.stepText(noData, clock: Lanes.clock).hasPrefix("no data from "))
  }

  @Test func readoutFormatsInEstateTime() throws {
    let s = Lanes.base + 7_200
    let at = Date(timeIntervalSince1970: s + 60)
    let evidence = Lanes.evidence(alerts: [Lanes.lane("a", intervals: [(s, s + 900)])])
    let critical = try #require(evidence.segments.first { $0.status == .critical })
    #expect(LaneAccessibility.readout(critical, at: at, clock: Lanes.clock)
      == "Critical: DiskFull at \(Lanes.time(s + 60))")
    let ok = try #require(evidence.segments.first { $0.status == .ok })
    #expect(LaneAccessibility.readout(ok, at: at, clock: Lanes.clock) == "OK at \(Lanes.time(s + 60))")
    let noData = try #require(Lanes.evidence(noData: nil).segments.first)
    #expect(LaneAccessibility.readout(noData, at: at, clock: Lanes.clock) == "no data at \(Lanes.time(s + 60))")
    let utc = EstateClock(timezone: "", fallback: false)
    #expect(LaneAccessibility.readout(ok, at: at, clock: utc)
      == "OK at \(utc.format(at)) (\(EstateClock.fallbackMarker))")
  }

  @Test func endpointStatusIsTheWorstSegment() {
    let s = Lanes.base + 3_600
    let gap = [(Lanes.base + 40_000)...(Lanes.base + 41_000)]
    let critical = Lanes.evidence(alerts: [Lanes.lane("a", intervals: [(s, s + 60)]),
                                           Lanes.lane("b", severity: "warning", intervals: [(s + 600, s + 700)])],
                                  noData: gap)
    #expect(LaneAccessibility.endpointStatus(critical) == .critical)
    let warning = Lanes.evidence(alerts: [Lanes.lane("b", severity: "warning", intervals: [(s, s + 60)])],
                                 noData: gap)
    #expect(LaneAccessibility.endpointStatus(warning) == .warning)
    #expect(LaneAccessibility.endpointStatus(Lanes.evidence(noData: gap, suppressed: true)) == .unknown)
    #expect(LaneAccessibility.endpointStatus(Lanes.evidence(suppressed: true)) == .suppressed)
    #expect(LaneAccessibility.endpointStatus(Lanes.evidence()) == .ok)
    #expect(LaneAccessibility.endpointStatus(Lanes.evidence(noData: nil)) == .unknown)
  }

  @Test func rankOrder() {
    let ordered: [TargetStatus] = [.ok, .suppressed, .unknown, .warning, .critical]
    #expect(ordered.map(LaneAccessibility.rank) == [0, 1, 2, 3, 4])
  }

  @Test func swimIntervalTextJoinsParts() throws {
    let rows = SeverityRows.build(lanes: IntervalHistoryPayload(
      effectiveStepSeconds: 60, fetchedAt: Lanes.iso(Lanes.window.upperBound),
      lanes: [Lanes.lane("a", intervals: [(Lanes.base, Lanes.base + 3_600)])],
      operation: ContractOperation.alertHistory.rawValue, range: .known(.h24), stale: false, target: nil,
      unit: "state"), tree: nil, window: DateInterval(start: Date(timeIntervalSince1970: Lanes.window.lowerBound),
                                                      end: Date(timeIntervalSince1970: Lanes.window.upperBound)))
    let interval = try #require(rows.first { !$0.ordered.isEmpty }?.ordered.first)
    #expect(MonitoringA11y.swimIntervalText(interval, tree: nil, clock: Lanes.clock)
      == "DiskFull — unmatched target — \(Lanes.time(Lanes.base)) → \(Lanes.time(Lanes.base + 3_600))")
  }
}
