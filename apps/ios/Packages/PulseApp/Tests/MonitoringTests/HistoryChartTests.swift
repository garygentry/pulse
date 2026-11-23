import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

@MainActor
@Suite("History chart")
struct HistoryChartTests {
  static let clock = EstateClock(timezone: "UTC", fallback: false)

  @Test func identifierRootsNeverHoldIDs() {
    let target = ChartSpec(source: .target(drilldownID: "host:web01", query: .hostCPUUtilization),
                           offeredRanges: [], defaultRange: nil)
    let checks = ChartSpec(source: .checks(endpoint: "endpoint:web01/https"), offeredRanges: [], defaultRange: nil)
    let alerts = ChartSpec(source: .alerts, offeredRanges: [], defaultRange: .h24)
    #expect(HistoryChart.identifierRoot(for: target, position: nil) == "chart.host.cpu.utilization")
    #expect(HistoryChart.identifierRoot(for: checks, position: 1) == "chart.checks.1")
    #expect(HistoryChart.identifierRoot(for: alerts, position: nil) == "chart.alerts")
    for spec in [target, checks] {
      let root = HistoryChart.identifierRoot(for: spec, position: 0)
      #expect(!root.contains("web01"))
    }
  }

  @Test func chartSourcesHaveIdentifiersInEveryFile() throws {
    let suffixes = [".range", ".plot", ".readout", ".stale", ".empty", ".refreshing", ".failure", ".retry",
                    ".showRange"]
    let text = try ["HistoryChart.swift", "ChartFailureView.swift"].map { name in
      try String(contentsOf: Self.chartsDirectory.appending(path: name), encoding: .utf8)
    }.joined()
    for suffix in suffixes { #expect(text.contains("\\(root)\(suffix)") || text.contains("\\(identifierRoot)\(suffix)"),
                                     "missing \(suffix)") }
  }

  static var chartsDirectory: URL {
    URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .appending(path: "Sources/Monitoring/Charts")
  }

  @Test func failureActions() {
    #expect(ChartFailureView.action(for: .sourceTimeout, waitingForOverload: false) == .retry)
    #expect(ChartFailureView.action(for: .overloaded(retryAfter: .seconds(3)), waitingForOverload: true) == .none)
    #expect(ChartFailureView.action(for: .overloaded(retryAfter: nil), waitingForOverload: false) == .retry)
    #expect(ChartFailureView.action(for: .targetNotFound, waitingForOverload: false) == .none)
    #expect(ChartFailureView.action(for: .notApplicable, waitingForOverload: false) == .none)
    #expect(ChartFailureView.action(for: .rangeUnsupported(suggested: .h6), waitingForOverload: false)
      == .showRange(.h6))
    #expect(ChartFailureView.action(for: .rangeUnsupported(suggested: nil), waitingForOverload: false) == .retry)
    #expect(ChartFailureView.action(for: .transport, waitingForOverload: true) == .none)
  }

  @Test func failureMessages() {
    #expect(ChartFailureView.message(for: .generic(message: "boom")) == "boom")
    #expect(ChartFailureView.message(for: .generic(message: "")) == "History unavailable")
    #expect(ChartFailureView.message(for: .transport) == "History unavailable")
    #expect(ChartFailureView.message(for: .limitExceeded) == "The history result exceeded a safety limit.")
    #expect(ChartFailureView.message(for: .bundle(kind: .unknown("new"))) == "Estate bundle failed to load")
    #expect(ChartFailureView.waitSeconds(.overloaded(retryAfter: .seconds(3))) == 3)
    #expect(ChartFailureView.waitSeconds(.overloaded(retryAfter: .milliseconds(200))) == 1)
    #expect(ChartFailureView.waitSeconds(.overloaded(retryAfter: nil)) == 1)
    #expect(ChartFailureView.waitSeconds(.sourceTimeout) == nil)
  }

  @Test func rangePickerVisibility() {
    #expect(!ChartRangePicker.isShown([.h24]))
    #expect(ChartRangePicker.isShown([.h1, .h24]))
    #expect(ChartRangePicker.highlighted(offered: [.h1, .h24], selection: nil, shown: .h24) == .h24)
    #expect(ChartRangePicker.highlighted(offered: [.h1, .h24], selection: .h1, shown: .h24) == .h1)
  }

  @Test func preparedSeriesWindowAndReadout() throws {
    let payload = try TestPayloads.payload(.targetHistory, as: HistoryPayload.self)
    let prepared = PreparedChart(.series(payload), alertKey: nil, fallbackLabel: "CPU")
    #expect(prepared.kind == .series)
    #expect(prepared.hasData)
    let end = try #require(payload.fetchedAt.date)
    #expect(prepared.window.end == end)
    let first = try #require(prepared.steps.first)
    #expect(prepared.window.contains(first))
    let latest = HistoryChart.readoutText(prepared, selectedDate: nil, clock: Self.clock)
    #expect(latest.hasPrefix("Latest: "))
    let selected = HistoryChart.readoutText(prepared, selectedDate: first, clock: Self.clock)
    #expect(selected.contains(" at \(Self.clock.format(first))"))
    let summary = ChartDescriptorText.summary(prepared, clock: Self.clock)
    #expect(summary.contains("minimum"))
  }

  @Test func preparedEmptySeriesHasNoData() throws {
    let payload = try TestPayloads.payload(.targetHistory, "empty", as: HistoryPayload.self)
    let prepared = PreparedChart(.series(payload), alertKey: nil)
    #expect(!prepared.hasData)
  }

  @Test func alertKeyWithNoLaneShowsNoMatchingLane() throws {
    let payload = try TestPayloads.payload(.alertHistory, as: IntervalHistoryPayload.self)
    let labels = LaneLabels(alertname: "NoSuchAlert-zzz", host: nil, instance: nil, service: nil, severity: nil)
    let key = AlertLaneKey(alertname: "NoSuchAlert-zzz", target: nil, labels: labels)
    let prepared = PreparedChart(.intervals(payload), alertKey: key)
    #expect(prepared.noMatchingLane)
    #expect(!prepared.hasData)
    #expect(prepared.summary.problemIntervals.isEmpty)
    let all = PreparedChart(.intervals(payload), alertKey: nil)
    #expect(!all.noMatchingLane)
    #expect(all.rowCount == payload.lanes.count)
  }
}
