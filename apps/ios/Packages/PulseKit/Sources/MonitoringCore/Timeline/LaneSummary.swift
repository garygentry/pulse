import Foundation
import PulseKit

/// The data a lane's VoiceOver value is built from. The text is assembled by the screen.
public struct LaneProblemSummary: Sendable, Equatable {
  /// Segments whose status is critical, warning or unknown (no data included), merged when adjacent with the same
  /// status, in time order, as dates.
  public let intervals: [(status: TargetStatus, interval: DateInterval)]
  /// The worst status in the window, ranked critical > warning > unknown > ok > suppressed.
  public let worst: TargetStatus
  /// The evidence's partial reason, so the summary can say "partial evidence".
  public let partial: PartialReason?

  /// Element-wise comparison (tuples are not `Equatable`).
  public static func == (l: Self, r: Self) -> Bool {
    l.worst == r.worst && l.partial == r.partial && l.intervals.count == r.intervals.count
      && zip(l.intervals, r.intervals).allSatisfy { $0.status == $1.status && $0.interval == $1.interval }
  }
}

/// Problem summaries for lanes and swimlane rows.
public enum LaneSummary {
  /// The lane's problem intervals, worst status and partial reason. A result with no segments (an invalid window)
  /// reads `.unknown`: there is no evidence that the lane is healthy.
  public static func make(_ result: LaneEvidenceResult) -> LaneProblemSummary {
    var merged: [(status: TargetStatus, start: Double, end: Double)] = []
    var worst: TargetStatus?
    for segment in result.segments {
      if worst.map({ rank(segment.status) > rank($0) }) ?? true { worst = segment.status }
      guard isProblem(segment.status), segment.end > segment.start else { continue }
      if let last = merged.last, last.status == segment.status, last.end == segment.start {
        merged[merged.count - 1].end = segment.end
      } else {
        merged.append((segment.status, segment.start, segment.end))
      }
    }
    let intervals = merged.map { item in
      (status: item.status,
       interval: DateInterval(start: Date(timeIntervalSince1970: item.start), end: Date(timeIntervalSince1970: item.end)))
    }
    return LaneProblemSummary(intervals: intervals, worst: worst ?? .unknown, partial: result.partial)
  }

  /// For a swimlane row: every interval in `row.ordered`, as dates (zero-length or inverted intervals skipped).
  public static func make(_ row: SeverityRow) -> [DateInterval] {
    row.ordered.compactMap { interval in
      guard interval.start.isFinite, interval.end.isFinite, interval.end >= interval.start else { return nil }
      return DateInterval(start: Date(timeIntervalSince1970: interval.start),
                          end: Date(timeIntervalSince1970: interval.end))
    }
  }

  static func isProblem(_ status: TargetStatus) -> Bool {
    status == .critical || status == .warning || status == .unknown
  }

  /// critical 4 > warning 3 > unknown 2 > ok 1 > suppressed 0.
  static func rank(_ status: TargetStatus) -> Int {
    switch status {
    case .critical: 4
    case .warning: 3
    case .unknown: 2
    case .ok: 1
    case .suppressed: 0
    }
  }
}
