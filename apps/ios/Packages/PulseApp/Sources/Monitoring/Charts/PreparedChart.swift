import Foundation
import MonitoringCore
import Observation
import PulseKit

/// One alert-history interval to draw, one row per lane.
struct PreparedInterval: Sendable, Equatable, Identifiable {
  /// `"<lane index>:<interval index>"`.
  let id: String
  /// The lane's row, 0-based in payload order.
  let row: Int
  /// The lane's alert name (server text).
  let rowLabel: String
  let interval: DateInterval
  let state: OpenEnum<IntervalState>
  /// The lane's raw history severity.
  let severity: String
}

/// Chart data prepared once per applied payload, off the main actor. Carries the input it was built from, so a
/// late preparation for an older input can be recognised and discarded.
struct PreparedChart: Sendable, Equatable {
  /// What the plot draws.
  enum Kind: Sendable, Equatable {
    /// Line segments.
    case series
    /// State bands (`estate.liveness`).
    case state
    /// Alert-history intervals.
    case intervals
    /// Endpoint check latency, failed checks and incidents.
    case endpoint
  }

  /// The loader data this was built from.
  let input: HistoryLoader.Data
  let kind: Kind
  /// Segments and bands; `nil` for intervals.
  let data: ChartData?
  let intervals: [PreparedInterval]
  /// The number of interval rows (lanes shown).
  let rowCount: Int
  /// Failed endpoint check times.
  let failedChecks: [Date]
  /// Endpoint incidents.
  let incidents: [DateInterval]
  let summary: ChartSummary
  /// The value unit (endpoint latency is milliseconds; intervals are `.state`).
  let unit: OpenEnum<MetricUnit>
  /// The range the server answered for.
  let range: RangeID?
  /// The x domain: the requested window ending at `fetchedAt`.
  let window: DateInterval
  /// The furthest a scrub snaps: the payload step, or the window over 200.
  let maxSnap: TimeInterval
  /// Time-ordered, distinct times a VoiceOver adjustment steps through.
  let steps: [Date]
  /// Alert detail only: no lane in the payload matches the alert.
  let noMatchingLane: Bool

  /// `true` when there is anything to draw.
  var hasData: Bool {
    switch kind {
    case .intervals: !intervals.isEmpty
    case .series, .state, .endpoint: data?.hasData ?? false
    }
  }

  init(_ input: HistoryLoader.Data, alertKey: AlertLaneKey?, fallbackLabel: String = "") {
    self.input = input
    self.summary = Self.summary(input, alertKey: alertKey)
    switch input {
    case .series(let payload):
      let data = ChartSeries.make(payload, fallbackLabel: fallbackLabel)
      let isState = payload.unit.known == .state
      self.kind = isState ? .state : .series
      self.data = data
      self.intervals = []
      self.rowCount = 0
      self.failedChecks = []
      self.incidents = []
      self.unit = payload.unit
      self.range = payload.range.known
      self.noMatchingLane = false
      let times = isState ? data.bands.map(\.interval.start) : Self.firstSeriesTimes(data.segments)
      self.window = Self.window(fetchedAt: payload.fetchedAt.date, range: range, extent: times)
      self.maxSnap = Self.snap(step: payload.effectiveStepSeconds, window: window)
      self.steps = times
    case .endpoint(let payload):
      let data = ChartSeries.make(payload, fallbackLabel: fallbackLabel)
      self.kind = .endpoint
      self.data = data
      self.intervals = []
      self.rowCount = 0
      self.failedChecks = payload.results.filter { !$0.success }.compactMap(\.timestamp.date).sorted()
      self.incidents = payload.incidents.compactMap(Self.dateInterval)
      self.unit = .known(.milliseconds)
      self.range = payload.range.known
      self.noMatchingLane = false
      let times = Self.firstSeriesTimes(data.segments)
      self.window = Self.window(fetchedAt: payload.fetchedAt.date, range: range, extent: times + failedChecks)
      self.maxSnap = Self.snap(step: payload.effectiveStepSeconds ?? 0, window: window)
      self.steps = times
    case .intervals(let payload):
      let lanes: [AlertHistoryLane]
      if let alertKey {
        if case .lanes(let own) = AlertLaneMatching.lanes(for: alertKey, in: payload) {
          lanes = own
          self.noMatchingLane = false
        } else {
          lanes = []
          self.noMatchingLane = true
        }
      } else {
        lanes = payload.lanes
        self.noMatchingLane = false
      }
      var items: [PreparedInterval] = []
      for (row, lane) in lanes.enumerated() {
        for (index, interval) in lane.intervals.enumerated() {
          guard let span = Self.dateInterval(interval) else { continue }
          items.append(PreparedInterval(id: "\(row):\(index)", row: row, rowLabel: lane.alertname, interval: span,
                                        state: interval.state, severity: lane.severity.rawValue))
        }
      }
      self.kind = .intervals
      self.data = nil
      self.intervals = items
      self.rowCount = lanes.count
      self.failedChecks = []
      self.incidents = []
      self.unit = .known(.state)
      self.range = payload.range.known
      let starts = Array(Set(items.map(\.interval.start))).sorted()
      self.window = Self.window(fetchedAt: payload.fetchedAt.date, range: range,
                                extent: starts + items.map(\.interval.end))
      self.maxSnap = Self.snap(step: payload.effectiveStepSeconds, window: window)
      self.steps = starts
    }
  }

  /// The summary overload for the data's shape. With an alert key, intervals are reduced to the alert's own lanes.
  static func summary(_ data: HistoryLoader.Data, alertKey: AlertLaneKey?) -> ChartSummary {
    switch data {
    case .series(let payload): return ChartSummary.make(payload)
    case .endpoint(let payload): return ChartSummary.make(payload)
    case .intervals(let payload):
      guard let alertKey else { return ChartSummary.make(payload, lanes: payload.lanes) }
      if case .lanes(let own) = AlertLaneMatching.lanes(for: alertKey, in: payload) {
        return ChartSummary.make(payload, lanes: own)
      }
      return ChartSummary.make(payload, lanes: [])
    }
  }

  /// The window `[fetchedAt − range, fetchedAt]`; without both, the data's extent (at least one second wide).
  static func window(fetchedAt: Date?, range: RangeID?, extent: [Date]) -> DateInterval {
    if let end = fetchedAt, let range {
      let seconds = Double(TimelineWindow.duration(of: range).components.seconds)
      return DateInterval(start: end.addingTimeInterval(-seconds), end: end)
    }
    let latest = [fetchedAt, extent.max()].compactMap { $0 }.max() ?? Date(timeIntervalSince1970: 0)
    let earliest = min(extent.min() ?? latest, latest)
    return DateInterval(start: earliest, end: max(latest, earliest.addingTimeInterval(1)))
  }

  /// The step when positive, else the window width over 200.
  static func snap(step: Double, window: DateInterval) -> TimeInterval {
    step.isFinite && step > 0 ? step : window.duration / 200
  }

  /// The distinct point times of the first series, in time order.
  static func firstSeriesTimes(_ segments: [ChartSegment]) -> [Date] {
    guard let first = segments.first?.seriesIndex else { return [] }
    return segments.filter { $0.seriesIndex == first }.flatMap { $0.points.map(\.t) }
  }

  /// A wire interval as dates; `nil` when either end is unparseable or the end precedes the start.
  static func dateInterval(_ interval: StatusInterval) -> DateInterval? {
    guard let start = interval.start.date, let end = interval.end.date, end >= start else { return nil }
    return DateInterval(start: start, end: end)
  }
}

extension HistoryLoader.Data {
  /// The payload is marked stale.
  var isStale: Bool {
    switch self {
    case .series(let p): p.stale
    case .intervals(let p): p.stale
    case .endpoint(let p): p.stale
    }
  }

  /// When the server read the data.
  var fetchedAt: Date? {
    switch self {
    case .series(let p): p.fetchedAt.date
    case .intervals(let p): p.fetchedAt.date
    case .endpoint(let p): p.fetchedAt.date
    }
  }

  /// The range the server answered for.
  var reportedRange: RangeID? {
    switch self {
    case .series(let p): p.range.known
    case .intervals(let p): p.range.known
    case .endpoint(let p): p.range.known
    }
  }

  /// The value unit shown under the title; `nil` for alert intervals.
  var metricUnit: MetricUnit? {
    switch self {
    case .series(let p): p.unit.known
    case .endpoint: .milliseconds
    case .intervals: nil
    }
  }
}

/// Holds the prepared chart and applies the stale-result rule: a preparation is assigned only when its task was not
/// cancelled and its input is still the current data. Cancelling a `.task` does not cancel a detached computation,
/// so an older preparation can finish after a newer one; this check discards it.
@MainActor @Observable
final class ChartPreparation {
  /// The last applied preparation.
  private(set) var prepared: PreparedChart?

  /// Prepares `input` with `compute` and assigns the result only if `!Task.isCancelled` and `current() == input`.
  /// A `nil` input clears `prepared`.
  func prepare(_ input: HistoryLoader.Data?, current: () -> HistoryLoader.Data?,
               compute: @Sendable (HistoryLoader.Data) async -> PreparedChart) async {
    guard let input else {
      prepared = nil
      return
    }
    let result = await compute(input)
    guard !Task.isCancelled, current() == input else { return }
    prepared = result
  }
}
