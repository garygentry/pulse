import Foundation
import PulseKit

/// One unbroken run of non-nil points of one series. A `nil` value ends a run; nothing is bridged or zero-filled.
public struct ChartSegment: Sendable, Equatable, Identifiable {
  /// `"<seriesIndex>:<segmentIndex>"`, the Swift Charts `series:` key.
  public let id: String
  public let seriesIndex: Int
  /// The series' display label: the first non-empty instance, host, service, key or integration label, else every
  /// label as `k=v` in key order, else the caller's fallback. Made unique within a chart with a `" (n)"` suffix.
  public let label: String
  public let points: [(t: Date, v: Double)]

  init(seriesIndex: Int, segmentIndex: Int, label: String, points: [(t: Date, v: Double)]) {
    self.id = "\(seriesIndex):\(segmentIndex)"
    self.seriesIndex = seriesIndex
    self.label = label
    self.points = points
  }

  /// Element-wise comparison (tuples are not `Equatable`).
  public static func == (l: Self, r: Self) -> Bool {
    l.id == r.id && l.seriesIndex == r.seriesIndex && l.label == r.label && l.points.count == r.points.count
      && zip(l.points, r.points).allSatisfy { $0.t == $1.t && $0.v == $1.v }
  }
}

/// A state-unit band (for example `estate.liveness`): a run of equal values.
public struct StateBand: Sendable, Equatable {
  public let interval: DateInterval
  public let value: Double
  /// `value == 0`: liveness is `up`, so 1 is live and 0 is down.
  public var isProblem: Bool { value == 0 }
}

/// A drawable chart.
public struct ChartData: Sendable, Equatable {
  public let segments: [ChartSegment]
  /// Non-empty only for the state unit.
  public let bands: [StateBand]
  /// The payload is marked stale.
  public let stale: Bool
  public let fetchedAt: Date?
  /// `true` when any value is non-nil (else the chart shows "no data in range", never a flat line).
  public let hasData: Bool
}

/// History payloads to drawable segments, plus value formatting.
public enum ChartSeries {
  /// One prepared point: epoch seconds and a finite value or `nil`.
  typealias Point = (t: Double, v: Double?)

  /// Label keys tried in order for a series' display label.
  static let targetLabelKeys = ["instance", "host", "service", "key", "integration"]

  /// - Points with a non-finite timestamp are dropped; a non-finite value becomes `nil`; points are sorted by time
  ///   (stable). Wire timestamps are epoch milliseconds.
  /// - Each series is split at every `nil` into segments; an isolated point is a one-point segment.
  /// - State unit: consecutive non-nil points with equal values form a band up to the next point's time; the last
  ///   band ends one step after the last point (at the last point when the step is not positive).
  public static func make(_ payload: HistoryPayload, fallbackLabel: String) -> ChartData {
    var segments: [ChartSegment] = []
    var bands: [StateBand] = []
    var hasData = false
    var seen = Set<String>()
    let isState = payload.unit.known == .state
    for (index, series) in payload.series.enumerated() {
      let points = prepared(series.points)
      let label = uniqueLabel(seriesLabel(series.labels, fallback: fallbackLabel), seen: &seen)
      if points.contains(where: { $0.v != nil }) { hasData = true }
      segments += split(points, seriesIndex: index, label: label)
      if isState { bands += stateBands(points, step: payload.effectiveStepSeconds) }
    }
    return ChartData(segments: segments, bands: bands, stale: payload.stale, fetchedAt: payload.fetchedAt.date,
                     hasData: hasData)
  }

  /// Endpoint latency from check history: one series of `durationMs`, split where a result has no duration.
  /// Results with an unparseable timestamp are dropped.
  public static func make(_ payload: EndpointHistoryPayload, fallbackLabel: String) -> ChartData {
    let points = endpointPoints(payload)
    let segments = split(points, seriesIndex: 0, label: fallbackLabel)
    return ChartData(segments: segments, bands: [], stale: payload.stale, fetchedAt: payload.fetchedAt.date,
                     hasData: points.contains { $0.v != nil })
  }

  /// The nearest point to `t` within `maxDistance` seconds, ties to the earlier. `nil` when none is close enough or
  /// when `t` falls inside a gap of the nearest point's series (between two of its segments).
  public static func nearest(_ segments: [ChartSegment], to t: Date, maxDistance: TimeInterval)
    -> (t: Date, v: Double)? {
    guard maxDistance >= 0 else { return nil }
    var best: (t: Date, v: Double, series: Int, distance: TimeInterval)?
    for segment in segments {
      for point in segment.points {
        let distance = abs(point.t.timeIntervalSince(t))
        guard distance <= maxDistance else { continue }
        if let current = best {
          if distance < current.distance || (distance == current.distance && point.t < current.t) {
            best = (point.t, point.v, segment.seriesIndex, distance)
          }
        } else {
          best = (point.t, point.v, segment.seriesIndex, distance)
        }
      }
    }
    guard let best else { return nil }
    let own = segments.filter { $0.seriesIndex == best.series }
    for (a, b) in zip(own, own.dropFirst()) {
      guard let end = a.points.last?.t, let start = b.points.first?.t else { continue }
      if t > end && t < start { return nil }
    }
    return (best.t, best.v)
  }

  /// Value text for readouts, axis labels, signal values and VoiceOver summaries (three significant digits, en-US).
  /// Non-finite → `"no value"`; zero → `"0"`; an unknown unit gives the number with no unit and no K/M/B/T scaling.
  public static func formatValue(_ v: Double, unit: OpenEnum<MetricUnit>) -> String {
    guard v.isFinite else { return "no value" }
    if v == 0 { return "0" }
    guard let known = unit.known else { return significant(v) }
    let scale = displayScale(abs(v), unit: known)
    return significant(v / scale.div) + scale.suffix
  }

  // MARK: Internals

  /// Points in epoch seconds, sorted by time (stable), non-finite timestamps dropped, non-finite values `nil`.
  static func prepared(_ points: [HistoryPoint]) -> [Point] {
    var result: [Point] = []
    result.reserveCapacity(points.count)
    var ascending = true
    for point in points where point.t.isFinite {
      let value = point.v.flatMap { $0.isFinite ? $0 : nil }
      let t = point.t / 1000
      if let last = result.last, t < last.t { ascending = false }
      result.append((t, value))
    }
    if !ascending {
      result = result.enumerated()
        .sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }
        .map(\.element)
    }
    return result
  }

  /// Endpoint results as points (seconds), sorted stably; a missing or non-finite duration is `nil`.
  static func endpointPoints(_ payload: EndpointHistoryPayload) -> [Point] {
    let points: [Point] = payload.results.compactMap { result in
      guard let t = CoreTime.seconds(result.timestamp) else { return nil }
      return (t, result.durationMs.flatMap { $0.isFinite ? $0 : nil })
    }
    return points.enumerated()
      .sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }
      .map(\.element)
  }

  static func split(_ points: [Point], seriesIndex: Int, label: String) -> [ChartSegment] {
    var segments: [ChartSegment] = []
    var run: [(t: Date, v: Double)] = []
    func flush() {
      guard !run.isEmpty else { return }
      segments.append(ChartSegment(seriesIndex: seriesIndex, segmentIndex: segments.count, label: label, points: run))
      run = []
    }
    for point in points {
      if let v = point.v { run.append((Date(timeIntervalSince1970: point.t), v)) } else { flush() }
    }
    flush()
    return segments
  }

  static func stateBands(_ points: [Point], step: Double) -> [StateBand] {
    var bands: [StateBand] = []
    var open: (start: Double, value: Double)?
    for point in points {
      if let current = open, point.v != current.value {
        bands.append(band(current.start, point.t, current.value))
        open = nil
      }
      if open == nil, let v = point.v { open = (point.t, v) }
    }
    if let current = open, let last = points.last {
      let end = step.isFinite && step > 0 ? last.t + step : last.t
      bands.append(band(current.start, end, current.value))
    }
    return bands
  }

  private static func band(_ start: Double, _ end: Double, _ value: Double) -> StateBand {
    StateBand(interval: DateInterval(start: Date(timeIntervalSince1970: start),
                                     end: Date(timeIntervalSince1970: max(start, end))),
              value: value)
  }

  static func seriesLabel(_ labels: [String: String], fallback: String) -> String {
    for key in targetLabelKeys {
      if let value = labels[key], !value.isEmpty { return value }
    }
    let keys = labels.keys.filter { $0 != "__name__" }.sorted(by: CodeUnitOrder.less)
    guard !keys.isEmpty else { return fallback }
    return keys.map { "\($0)=\(labels[$0] ?? "")" }.joined(separator: ", ")
  }

  private static func uniqueLabel(_ base: String, seen: inout Set<String>) -> String {
    var label = base
    var k = 2
    while seen.contains(label) {
      label = "\(base) (\(k))"
      k += 1
    }
    seen.insert(label)
    return label
  }

  static let countScales: [(div: Double, suffix: String)] = [(1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")]
  static let byteUnits = ["B", "KiB", "MiB", "GiB", "TiB", "PiB"]

  static func secondsScale(_ m: Double) -> (div: Double, suffix: String) {
    if m > 0 && m < 1e-3 { return (1e-6, " µs") }
    if m > 0 && m < 1 { return (1e-3, " ms") }
    if m < 120 { return (1, " s") }
    if m < 7200 { return (60, " min") }
    return (3600, " h")
  }

  static func displayScale(_ magnitude: Double, unit: MetricUnit) -> (div: Double, suffix: String) {
    let m = magnitude.isFinite ? abs(magnitude) : 0
    switch unit {
    case .percent:
      return (1, " %")
    case .bytes:
      var u = 0
      while u < byteUnits.count - 1 && m >= pow(1024, Double(u + 1)) { u += 1 }
      return (pow(1024, Double(u)), " " + byteUnits[u])
    case .seconds:
      return secondsScale(m)
    case .milliseconds:
      let s = secondsScale(m / 1000)
      return (s.div * 1000, s.suffix)
    case .count, .scalar, .state:
      return countScales.first { m >= $0.div } ?? (1, "")
    }
  }

  private static let numberStyle = FloatingPointFormatStyle<Double>(locale: Locale(identifier: "en_US"))
    .precision(.significantDigits(1...3))
    .rounded(rule: .toNearestOrAwayFromZero)

  /// Three significant digits, en-US grouping, trailing zeros trimmed, never `"-0"`.
  static func significant(_ x: Double) -> String {
    let text = x.formatted(numberStyle)
    if text.hasPrefix("-"), text.dropFirst().allSatisfy({ $0 == "0" || $0 == "." }) { return String(text.dropFirst()) }
    return text
  }
}
