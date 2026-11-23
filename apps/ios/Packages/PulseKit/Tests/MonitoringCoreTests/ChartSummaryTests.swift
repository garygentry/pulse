import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("ChartSummary gives min, max, latest, problem intervals and gaps")
struct ChartSummaryTests {
  typealias P = ChartSeriesTests

  @Test("min / max / latest over every series; first series wins a latest tie")
  func values() {
    let summary = ChartSummary.make(P.payload([[(0, 5), (60, -2), (120, 7)], [(0, 9), (120, 1)]]))
    #expect(summary.minimum == -2)
    #expect(summary.maximum == 9)
    #expect(summary.latest == 7)
    #expect(summary.unit == .known(.percent))
    #expect(summary.range == .h1)
    #expect(summary.problemIntervals.isEmpty)
  }

  @Test("Internal gaps are counted; leading and trailing absence is not")
  func gaps() {
    let summary = ChartSummary.make(P.payload([[(0, nil), (60, 1), (120, nil), (180, nil), (240, 2), (300, nil), (360, 3), (420, nil)]]))
    #expect(summary.gapCount == 2)
    #expect(summary.latest == 3)
  }

  @Test("An empty payload gives all-nil values, no intervals and gapCount 0")
  func empty() {
    let summary = ChartSummary.make(P.payload([]))
    #expect(summary.minimum == nil && summary.maximum == nil && summary.latest == nil)
    #expect(summary.problemIntervals.isEmpty)
    #expect(summary.gapCount == 0)
  }

  @Test("A state chart's problem intervals are its zero bands and it has no unit")
  func state() {
    let summary = ChartSummary.make(P.payload([[(0, 1), (30, 0), (60, 0), (90, 1)]], unit: .state, step: 30))
    #expect(summary.unit == nil)
    #expect(summary.problemIntervals == [TimelineBuilders.window(30, 90)])
  }

  @Test("Alert history: the merged union of lane intervals")
  func alertHistory() {
    let lanes = [TimelineBuilders.lane("a", target: nil, intervals: [(100, 200), (500, 600)]),
                 TimelineBuilders.lane("b", target: nil, intervals: [(150, 300), (300, 350), (900, 950)])]
    let summary = ChartSummary.make(TimelineBuilders.payload(lanes), lanes: lanes)
    #expect(summary.problemIntervals == [TimelineBuilders.window(100, 350), TimelineBuilders.window(500, 600),
                                         TimelineBuilders.window(900, 950)])
    #expect(summary.minimum == nil && summary.unit == nil && summary.gapCount == 0)
  }

  @Test("Check history: latency statistics and incidents ∪ failed results")
  func checks() throws {
    let payload = try TimelineBuilders.fixture(.checkHistory, "typical", as: EndpointHistoryPayload.self)
    let summary = ChartSummary.make(payload)
    let durations = payload.results.compactMap(\.durationMs)
    #expect(summary.minimum == durations.min())
    #expect(summary.maximum == durations.max())
    #expect(summary.unit == .known(.milliseconds))
    #expect(!summary.problemIntervals.isEmpty)
    for (a, b) in zip(summary.problemIntervals, summary.problemIntervals.dropFirst()) { #expect(a.end < b.start) }
  }
}
