import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("LaneSummary reduces lane evidence and swimlane rows to problem intervals")
struct LaneSummaryTests {
  static func seg(_ start: Double, _ end: Double, _ status: TargetStatus, _ cause: SegmentCause = .alert,
                  names: [String] = []) -> LaneSegment {
    LaneSegment(start: start, end: end, status: status, cause: cause, alertnames: names)
  }

  static func result(_ segments: [LaneSegment], partial: PartialReason? = nil) -> LaneEvidenceResult {
    LaneEvidenceResult(segments: segments, partial: partial, coverageSince: nil)
  }

  static func dates(_ start: Double, _ end: Double) -> DateInterval {
    DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
  }

  @Test("Adjacent same-status problem segments merge (different causes or names still merge)")
  func merges() {
    let summary = LaneSummary.make(Self.result([
      Self.seg(0, 10, .critical, names: ["A"]),
      Self.seg(10, 20, .critical, names: ["A", "B"]),
      Self.seg(20, 30, .warning),
      Self.seg(30, 40, .unknown, .noData),
      Self.seg(40, 50, .unknown, .check),
    ]))
    #expect(summary.intervals.map(\.status) == [.critical, .warning, .unknown])
    #expect(summary.intervals.map(\.interval) == [Self.dates(0, 20), Self.dates(20, 30), Self.dates(30, 50)])
  }

  @Test("ok and suppressed segments are excluded and split otherwise-equal problem runs")
  func excludesQuiet() {
    let summary = LaneSummary.make(Self.result([
      Self.seg(0, 10, .ok, .ok),
      Self.seg(10, 20, .warning),
      Self.seg(20, 30, .suppressed, .suppressed),
      Self.seg(30, 40, .warning),
      Self.seg(40, 50, .ok, .ok),
    ]))
    #expect(summary.intervals.map(\.interval) == [Self.dates(10, 20), Self.dates(30, 40)])
    #expect(summary.intervals.allSatisfy { $0.status == .warning })
  }

  @Test("Worst ranks critical > warning > unknown > ok > suppressed")
  func worst() {
    let order: [TargetStatus] = [.suppressed, .ok, .unknown, .warning, .critical]
    for (index, expected) in order.enumerated() {
      let segments = order[...index].enumerated().map { i, status in
        Self.seg(Double(i * 10), Double(i * 10 + 10), status)
      }
      let worst = LaneSummary.make(Self.result(Array(segments.reversed()))).worst
      #expect(worst == expected)
    }
    let suppressedOnly = LaneSummary.make(Self.result([Self.seg(0, 10, .suppressed, .suppressed)]))
    #expect(suppressedOnly.worst == .suppressed)
    #expect(suppressedOnly.intervals.isEmpty)
    let none = LaneSummary.make(Self.result([]))
    #expect(none.worst == .unknown)
  }

  @Test("The partial reason passes through", arguments: [PartialReason?.none, .notLoaded, .coverageLimited])
  func partial(_ reason: PartialReason?) {
    let summary = LaneSummary.make(Self.result([Self.seg(0, 10, .ok, .ok)], partial: reason))
    #expect(summary.partial == reason)
  }

  @Test("LaneProblemSummary == compares intervals element-wise")
  func equality() {
    let a = LaneSummary.make(Self.result([Self.seg(0, 10, .critical), Self.seg(10, 20, .ok, .ok)]))
    let same = LaneSummary.make(Self.result([Self.seg(0, 10, .critical), Self.seg(10, 20, .ok, .ok)]))
    #expect(a == same)
    let otherStatus = LaneSummary.make(Self.result([Self.seg(0, 10, .warning), Self.seg(10, 20, .critical)]))
    let otherSpan = LaneSummary.make(Self.result([Self.seg(0, 11, .critical), Self.seg(11, 20, .ok, .ok)]))
    let extra = LaneSummary.make(Self.result([
      Self.seg(0, 10, .critical), Self.seg(10, 15, .ok, .ok), Self.seg(15, 20, .critical),
    ]))
    let otherPartial = LaneSummary.make(Self.result([Self.seg(0, 10, .critical), Self.seg(10, 20, .ok, .ok)],
                                                    partial: .loading))
    #expect(a != otherStatus)
    #expect(a != otherSpan)
    #expect(a != extra)
    #expect(a != otherPartial)
  }

  @Test("A severity row gives every ordered interval as dates")
  func row() {
    let intervals = [
      SwimInterval(laneID: "a", alertname: "A", severity: .critical, target: nil, unmatched: true, start: 0, end: 10),
      SwimInterval(laneID: "b", alertname: "B", severity: .critical, target: nil, unmatched: true, start: 5, end: 30),
    ]
    let row = SeverityRow(severity: .critical, subLanes: [], ordered: intervals, rowStatus: "critical")
    let dates = LaneSummary.make(row)
    #expect(dates == [Self.dates(0, 10), Self.dates(5, 30)])
  }

  @Test("Real lane evidence from the alert-history typical fixture summarises without gaps or overlaps")
  func fromFixture() throws {
    let payload = try TimelineBuilders.fixture(.alertHistory, "typical", as: IntervalHistoryPayload.self)
    let fetched = try #require(CoreTime.seconds(payload.fetchedAt))
    let window = (fetched - 86_400)...fetched
    let input = LaneEvidenceInput(window: window, alerts: payload.lanes, checks: [], checksNotLoaded: false,
                                  noData: [], preCoverageIsNoData: false, suppressed: false)
    let summary = LaneSummary.make(LaneEvidence.segments(input))
    for (left, right) in zip(summary.intervals, summary.intervals.dropFirst()) {
      #expect(left.interval.end <= right.interval.start)
      if left.interval.end == right.interval.start { #expect(left.status != right.status) }
    }
  }
}
