import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("ChartSeries splits series at gaps, never bridging, and formats values")
struct ChartSeriesTests {
  /// Points given in epoch seconds; the wire carries milliseconds.
  static func payload(_ series: [[(Double, Double?)]], unit: MetricUnit = .percent, step: Double = 60,
                      labels: [[String: String]]? = nil) -> HistoryPayload {
    HistoryPayload(
      effectiveStepSeconds: step, fetchedAt: "2026-01-01T00:00:00.000Z", queryId: .known(.hostCPUUtilization),
      range: .known(.h1),
      series: series.enumerated().map { index, points in
        HistorySeries(labels: labels?[index] ?? [:], points: points.map { HistoryPoint(t: $0.0 * 1000, v: $0.1) })
      },
      stale: false, target: nil, unit: .known(unit))
  }

  static func times(_ segment: ChartSegment) -> [Double] { segment.points.map(\.t.timeIntervalSince1970) }

  @Test("A nil value splits a segment and no interpolated point exists")
  func nilSplits() {
    let data = ChartSeries.make(Self.payload([[(0, 1), (60, 2), (120, nil), (180, 4), (240, 5)]]), fallbackLabel: "CPU")
    #expect(data.segments.count == 2)
    #expect(data.segments.map(\.id) == ["0:0", "0:1"])
    let first = data.segments[0], second = data.segments[1]
    #expect(Self.times(first) == [0, 60])
    #expect(Self.times(second) == [180, 240])
    let all = data.segments.flatMap(\.points)
    #expect(all.count == 4)
    #expect(!all.contains { $0.t.timeIntervalSince1970 == 120 })
    #expect(data.hasData)
    #expect(first.label == "CPU")
  }

  @Test("Non-finite values become gaps; non-finite timestamps are dropped; points sorted")
  func nonFinite() {
    let data = ChartSeries.make(Self.payload([[(120, 3), (.nan, 9), (0, 1), (60, .infinity), (.infinity, 9)]]),
                                fallbackLabel: "x")
    #expect(data.segments.count == 2)
    #expect(Self.times(data.segments[0]) == [0])
    #expect(Self.times(data.segments[1]) == [120])
  }

  @Test("All-nil and empty series have no data")
  func noData() {
    #expect(!ChartSeries.make(Self.payload([[(0, nil), (60, nil)]]), fallbackLabel: "x").hasData)
    let empty = ChartSeries.make(Self.payload([]), fallbackLabel: "x")
    #expect(!empty.hasData)
    #expect(empty.segments.isEmpty)
  }

  @Test("State bands: runs of equal values, the last ending one step after the last point")
  func stateBands() {
    let data = ChartSeries.make(Self.payload([[(0, 1), (30, 1), (60, 0), (90, 0), (120, nil), (150, 1)]],
                                             unit: .state, step: 30), fallbackLabel: "Live")
    let bands = data.bands.map { [$0.interval.start.timeIntervalSince1970, $0.interval.end.timeIntervalSince1970, $0.value] }
    #expect(bands == [[0, 60, 1], [60, 120, 0], [150, 180, 1]])
    #expect(data.bands.map(\.isProblem) == [false, true, false])
    #expect(ChartSeries.make(Self.payload([[(0, 1)]]), fallbackLabel: "x").bands.isEmpty)
  }

  @Test("Labels: target keys first, then k=v, then the fallback; duplicates numbered")
  func labels() {
    let data = ChartSeries.make(Self.payload([[(0, 1)], [(0, 1)], [(0, 1)], [(0, 1)]],
      labels: [["host": "web01", "instance": ""], ["host": "web01"], ["b": "2", "a": "1", "__name__": "up"], [:]]),
      fallbackLabel: "CPU")
    #expect(data.segments.map(\.label) == ["web01", "web01 (2)", "a=1, b=2", "CPU"])
  }

  @Test("The history-target typical fixture's first point lies inside fetchedAt − range … fetchedAt")
  func timestampUnit() throws {
    let payload = try TimelineBuilders.fixture(.targetHistory, "typical", as: HistoryPayload.self)
    let data = ChartSeries.make(payload, fallbackLabel: "x")
    let first = try #require(data.segments.first?.points.first?.t)
    let fetchedAt = try #require(payload.fetchedAt.date)
    let range = try #require(payload.range.known)
    let start = fetchedAt.addingTimeInterval(-TimelineWindow.seconds(range))
    #expect(first >= start && first <= fetchedAt, "first point \(first) outside \(start)…\(fetchedAt)")
  }

  @Test("Endpoint latency: one series of durations, split where a duration is missing")
  func endpoint() throws {
    let payload = try TimelineBuilders.fixture(.checkHistory, "typical", as: EndpointHistoryPayload.self)
    let data = ChartSeries.make(payload, fallbackLabel: "Latency")
    let nilCount = payload.results.filter { $0.durationMs == nil }.count
    #expect(data.segments.flatMap(\.points).count == payload.results.count - nilCount)
    #expect(data.segments.count >= (nilCount > 0 ? 2 : 1))
    #expect(data.bands.isEmpty)
  }

  @Test("nearest: within distance, ties to the earlier, nil on a gap or out of reach")
  func nearest() {
    let segments = ChartSeries.make(Self.payload([[(0, 1), (60, 2), (120, nil), (180, 4)]]), fallbackLabel: "x").segments
    let at = { (t: Double, d: Double) in ChartSeries.nearest(segments, to: Date(timeIntervalSince1970: t), maxDistance: d) }
    #expect(at(50, 60)?.v == 2)
    #expect(at(30, 60)?.v == 1)
    #expect(at(60, 0)?.v == 2)
    #expect(at(120, 120) == nil)
    #expect(at(100, 120) == nil)
    #expect(at(400, 60) == nil)
    #expect(at(180, 10)?.v == 4)
  }

  @Test("An unknown unit gives the number only, with no unit and no K/M/B/T scaling")
  func unknownUnit() {
    #expect(ChartSeries.formatValue(1_234_567, unit: .unknown("furlongs")) == "1,230,000")
    #expect(ChartSeries.formatValue(42.123, unit: .unknown("x")) == "42.1")
    #expect(ChartSeries.formatValue(0, unit: .unknown("x")) == "0")
    #expect(ChartSeries.formatValue(.nan, unit: .unknown("x")) == "no value")
  }

  @Test("Negative zero prints 0, never -0")
  func negativeZero() {
    #expect(ChartSeries.significant(-0.0) == "0")
    #expect(ChartSeries.formatValue(-0.0, unit: .known(.percent)) == "0")
  }
}
