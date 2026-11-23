import Accessibility
import AppShell
import Foundation
import MonitoringCore
import PulseKit
import SwiftUI

/// The audio graph for one chart. Numeric axes for value charts; state and interval charts add a category axis.
struct HistoryChartDescriptor: AXChartDescriptorRepresentable {
  let prepared: PreparedChart
  let clock: EstateClock
  let title: String
  /// The value unit's display name (the y axis title).
  let unit: String

  func makeChartDescriptor() -> AXChartDescriptor {
    let window = prepared.window
    let lower = window.start.timeIntervalSince1970
    let clock = clock
    let x = AXNumericDataAxisDescriptor(title: String(localized: MonitoringStrings.chartAxisTime),
                                        range: lower...max(window.end.timeIntervalSince1970, lower + 1),
                                        gridlinePositions: []) { clock.format(Date(timeIntervalSince1970: $0)) }
    let summary = ChartDescriptorText.summary(prepared, clock: clock)
    switch prepared.kind {
    case .series, .endpoint:
      let minimum = prepared.summary.minimum ?? 0
      let maximum = max(prepared.summary.maximum ?? 1, minimum + 1)
      let valueUnit = prepared.unit
      let y = AXNumericDataAxisDescriptor(title: unit, range: minimum...maximum, gridlinePositions: []) {
        ChartSeries.formatValue($0, unit: valueUnit)
      }
      var order: [String] = []
      var points: [String: [AXDataPoint]] = [:]
      for segment in prepared.data?.segments ?? [] {
        if points[segment.label] == nil { order.append(segment.label) }
        points[segment.label, default: []] += segment.points.map {
          AXDataPoint(x: $0.t.timeIntervalSince1970, y: $0.v)
        }
      }
      let series = order.map { AXDataSeriesDescriptor(name: $0, isContinuous: true, dataPoints: points[$0] ?? []) }
      return AXChartDescriptor(title: title, summary: summary, xAxis: x, yAxis: y, additionalAxes: [],
                               series: series)
    case .state:
      let live = String(localized: MonitoringStrings.chartStateLive)
      let down = String(localized: MonitoringStrings.chartStateDown)
      let y = AXNumericDataAxisDescriptor(title: String(localized: MonitoringStrings.chartAxisState), range: 0...1,
                                          gridlinePositions: []) { $0 >= 0.5 ? live : down }
      let category = AXCategoricalDataAxisDescriptor(title: String(localized: MonitoringStrings.chartAxisState),
                                                     categoryOrder: [down, live])
      let points = (prepared.data?.bands ?? []).map { band in
        AXDataPoint(x: band.interval.start.timeIntervalSince1970, y: band.isProblem ? 0 : 1,
                    additionalValues: [.category(band.isProblem ? down : live)])
      }
      return AXChartDescriptor(title: title, summary: summary, xAxis: x, yAxis: y, additionalAxes: [category],
                               series: [AXDataSeriesDescriptor(name: title, isContinuous: false, dataPoints: points)])
    case .intervals:
      let rows = prepared.intervals.reduce(into: [Int: String]()) { $0[$1.row] = $0[$1.row] ?? $1.rowLabel }
      let y = AXNumericDataAxisDescriptor(title: String(localized: MonitoringStrings.chartAxisState),
                                          range: 0...Double(max(prepared.rowCount - 1, 1)),
                                          gridlinePositions: []) { rows[Int($0.rounded())] ?? "" }
      let words = prepared.intervals.map { ChartDescriptorText.stateWord($0) }
      var categories: [String] = []
      for word in words where !categories.contains(word) { categories.append(word) }
      let category = AXCategoricalDataAxisDescriptor(title: String(localized: MonitoringStrings.chartAxisState),
                                                     categoryOrder: categories)
      let points = zip(prepared.intervals, words).map { item, word in
        AXDataPoint(x: item.interval.start.timeIntervalSince1970, y: Double(item.row),
                    additionalValues: [.category(word)], label: item.rowLabel)
      }
      return AXChartDescriptor(title: title, summary: summary, xAxis: x, yAxis: y, additionalAxes: [category],
                               series: [AXDataSeriesDescriptor(name: title, isContinuous: false, dataPoints: points)])
    }
  }
}

/// Spoken chart summaries.
enum ChartDescriptorText {
  /// "<range>: minimum <min>, maximum <max>, latest <latest>[, with N gaps][, stale][; problem intervals: …]".
  /// State and interval charts list their problem intervals instead of minimum and maximum.
  static func summary(_ prepared: PreparedChart, clock: EstateClock) -> String {
    summary(prepared.summary, clock: clock, listsProblems: prepared.kind == .state || prepared.kind == .intervals)
  }

  static func summary(_ summary: ChartSummary, clock: EstateClock, listsProblems: Bool) -> String {
    var parts: [String] = []
    let unit = summary.unit ?? .known(.scalar)
    if !listsProblems {
      if let minimum = summary.minimum, let maximum = summary.maximum, let latest = summary.latest {
        parts.append(String(localized: MonitoringStrings.chartSummaryValues(
          ChartSeries.formatValue(minimum, unit: unit), ChartSeries.formatValue(maximum, unit: unit),
          ChartSeries.formatValue(latest, unit: unit))))
      } else {
        parts.append(String(localized: MonitoringStrings.chartSummaryNoValues))
      }
    }
    if summary.gapCount > 0 { parts.append(String(localized: MonitoringStrings.chartSummaryGaps(summary.gapCount))) }
    if summary.stale { parts.append(String(localized: MonitoringStrings.chartSummaryStale)) }
    var text = parts.joined(separator: ", ")
    let spans = summary.problemIntervals.map {
      String(localized: MonitoringStrings.chartSpan(clock.format($0.start), clock.format($0.end)))
    }
    if !spans.isEmpty {
      let problems = String(localized: MonitoringStrings.chartSummaryProblems(spans.joined(separator: ", ")))
      text = text.isEmpty ? problems : "\(text); \(problems)"
    } else if listsProblems {
      let none = String(localized: MonitoringStrings.chartSummaryNoProblems)
      text = text.isEmpty ? none : "\(text); \(none)"
    }
    guard let range = summary.range else { return text }
    return "\(String(localized: MonitoringStrings.chartRangeSpoken(range))): \(text)"
  }

  /// An interval's state word from the interval status table.
  static func stateWord(_ interval: PreparedInterval) -> String {
    String(localized: StatusTables.interval(state: interval.state,
                                            severity: StatusTables.alertSeverityKey(interval.severity)).label)
  }
}
