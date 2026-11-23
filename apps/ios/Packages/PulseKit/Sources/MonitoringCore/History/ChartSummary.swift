import Foundation
import PulseKit

/// Accessibility and audio-graph summary of one chart.
public struct ChartSummary: Sendable, Equatable {
  /// The range shown; `nil` is the server default.
  public let range: RangeID?
  /// Smallest non-`nil` value; `nil` with no points.
  public let minimum: Double?
  /// Largest non-`nil` value; `nil` with no points.
  public let maximum: Double?
  /// The non-`nil` value at the latest time; `nil` with no points.
  public let latest: Double?
  /// The series unit; `nil` for state and interval charts.
  public let unit: OpenEnum<MetricUnit>?
  /// Problem intervals in the window, for state charts and lanes.
  public let problemIntervals: [DateInterval]
  /// Number of gaps (runs of `nil` points between two values of one series).
  public let gapCount: Int
  /// The payload is marked stale.
  public let stale: Bool
}

extension ChartSummary {
  /// Series charts: min and max over all values; `latest` is the value at the greatest time (first series wins a
  /// tie); problem intervals are the zero-valued bands of a state chart; leading and trailing absence is not a gap.
  public static func make(_ payload: HistoryPayload) -> ChartSummary {
    var stats = Stats()
    var problems: [DateInterval] = []
    let isState = payload.unit.known == .state
    for series in payload.series {
      let points = ChartSeries.prepared(series.points)
      stats.add(points)
      if isState {
        problems += ChartSeries.stateBands(points, step: payload.effectiveStepSeconds)
          .filter(\.isProblem).map(\.interval)
      }
    }
    return ChartSummary(range: payload.range.known, minimum: stats.minimum, maximum: stats.maximum,
                        latest: stats.latest, unit: isState ? nil : payload.unit,
                        problemIntervals: merged(problems), gapCount: stats.gaps, stale: payload.stale)
  }

  /// Alert history: no values or unit; problem intervals are the merged union of every interval of `lanes`.
  public static func make(_ payload: IntervalHistoryPayload, lanes: [AlertHistoryLane]) -> ChartSummary {
    var intervals: [DateInterval] = []
    for lane in lanes {
      for interval in lane.intervals {
        guard let start = CoreTime.seconds(interval.start), let end = CoreTime.seconds(interval.end), end >= start
        else { continue }
        intervals.append(DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end)))
      }
    }
    return ChartSummary(range: payload.range.known, minimum: nil, maximum: nil, latest: nil, unit: nil,
                        problemIntervals: merged(intervals), gapCount: 0, stale: payload.stale)
  }

  /// Check history: latency statistics over `durationMs`; problem intervals are incidents and failed results (each
  /// up to the next result, the last one step long), merged; unit milliseconds.
  public static func make(_ payload: EndpointHistoryPayload) -> ChartSummary {
    let points = ChartSeries.endpointPoints(payload)
    var stats = Stats()
    stats.add(points)
    var intervals: [DateInterval] = []
    for incident in payload.incidents {
      guard let start = CoreTime.seconds(incident.start), let end = CoreTime.seconds(incident.end), end >= start
      else { continue }
      intervals.append(DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end)))
    }
    let results: [(t: Double, success: Bool)] = payload.results
      .compactMap { result in CoreTime.seconds(result.timestamp).map { ($0, result.success) } }
      .enumerated()
      .sorted { $0.element.t != $1.element.t ? $0.element.t < $1.element.t : $0.offset < $1.offset }
      .map(\.element)
    let step = payload.effectiveStepSeconds.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 0
    for (index, result) in results.enumerated() where !result.success {
      let end = index + 1 < results.count ? results[index + 1].t : result.t + step
      intervals.append(DateInterval(start: Date(timeIntervalSince1970: result.t),
                                    end: Date(timeIntervalSince1970: max(result.t, end))))
    }
    return ChartSummary(range: payload.range.known, minimum: stats.minimum, maximum: stats.maximum,
                        latest: stats.latest, unit: .known(.milliseconds), problemIntervals: merged(intervals),
                        gapCount: stats.gaps, stale: payload.stale)
  }

  /// Sorted by start; overlapping or touching intervals merged.
  static func merged(_ intervals: [DateInterval]) -> [DateInterval] {
    let sorted = intervals.sorted { $0.start != $1.start ? $0.start < $1.start : $0.end < $1.end }
    var result: [DateInterval] = []
    for interval in sorted {
      if let last = result.last, interval.start <= last.end {
        result[result.count - 1] = DateInterval(start: last.start, end: max(last.end, interval.end))
      } else {
        result.append(interval)
      }
    }
    return result
  }

  /// Running min / max / latest and gap count over prepared series.
  private struct Stats {
    var minimum: Double?
    var maximum: Double?
    var latest: Double?
    var latestT: Double?
    var gaps = 0

    mutating func add(_ points: [ChartSeries.Point]) {
      var seenValue = false
      var inGap = false
      for point in points {
        guard let v = point.v else {
          if seenValue { inGap = true }
          continue
        }
        if inGap { gaps += 1; inGap = false }
        seenValue = true
        minimum = Swift.min(minimum ?? v, v)
        maximum = Swift.max(maximum ?? v, v)
        if latestT.map({ point.t > $0 }) ?? true {
          latestT = point.t
          latest = v
        }
      }
    }
  }
}
