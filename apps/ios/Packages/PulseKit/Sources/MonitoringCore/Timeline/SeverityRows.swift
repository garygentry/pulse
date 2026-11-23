import Foundation
import PulseKit

/// One swimlane interval, epoch seconds.
public struct SwimInterval: Sendable, Equatable {
  /// The source history lane id.
  public let laneID: String
  /// The alert name.
  public let alertname: String
  /// The interval's severity row.
  public let severity: SeverityKey
  /// The attributed target; `nil` when unattributed.
  public let target: TargetRef?
  /// Attribution is not `matched`, there is no target, or the target is not in the lane tree.
  public let unmatched: Bool
  /// Start, epoch seconds (inclusive).
  public let start: Double
  /// End, epoch seconds (exclusive).
  public let end: Double

  /// Row and `ForEach` identity: lane id and start.
  public var identity: String { "\(laneID)|\(start)" }
}

/// One visual sub-lane of a severity row.
public struct SubLane: Sendable, Equatable {
  /// Zero-based sub-lane index.
  public let index: Int
  /// Intervals packed into this sub-lane.
  public let intervals: [SwimInterval]
  /// Intervals folded into this sub-lane beyond the visible cap; 0 when none.
  public let overflow: Int
}

/// One severity row of the swimlane.
public struct SeverityRow: Sendable, Equatable, Identifiable {
  /// `severity`.
  public var id: SeverityKey { severity }
  /// The row's severity.
  public let severity: SeverityKey
  /// At most `maxSubLanes` packed sub-lanes.
  public let subLanes: [SubLane]
  /// Sorted by (start, end, laneID): the VoiceOver traversal order.
  public let ordered: [SwimInterval]
  /// `"ok"` when nothing fires in the window, else the row severity's swimlane status key; a `TargetStatus` raw
  /// value.
  public let rowStatus: String
  /// The visible sub-lane cap.
  public static let maxSubLanes = 4
}

/// Alert-history severity rows and sub-lane packing.
public enum SeverityRows {
  /// The fixed row order; `unknown` appears only when it has an interval in the window.
  static let rowOrder: [SeverityKey] = [.critical, .warning, .info, .unknown]
  /// The target text for an unmatched interval.
  static let unmatchedTargetText = "unmatched target"

  /// Rows critical, warning, info, then unknown only when an unknown interval intersects the window.
  ///
  /// Intervals keep their true bounds and are filtered (not truncated) to those intersecting `window`; unparseable
  /// or zero-length intervals are skipped. A severity outside the contract goes to the unknown row. Each row is
  /// sorted by (start, end, lane id code units) and packed greedily into at most four sub-lanes; an interval that
  /// fits none goes to the last sub-lane and counts as overflow. Returns `[]` when the payload has no parseable
  /// interval at all.
  public static func build(lanes payload: IntervalHistoryPayload, tree: LaneTree?, window: DateInterval) -> [SeverityRow] {
    build(lanes: payload, tree: tree, window: window, dropsOutOfContractSeverity: false)
  }

  /// `build`, optionally dropping intervals of severities outside the contract as the web does (parity only).
  static func build(lanes payload: IntervalHistoryPayload, tree: LaneTree?, window: DateInterval,
                    dropsOutOfContractSeverity: Bool) -> [SeverityRow] {
    let windowStart = window.start.timeIntervalSince1970
    let windowEnd = window.end.timeIntervalSince1970
    let index = tree?.index()
    var buckets: [SeverityKey: [SwimInterval]] = [:]
    var any = false
    for lane in payload.lanes {
      let unmatched: Bool
      if lane.attribution.known != .matched {
        unmatched = true
      } else if let target = lane.target {
        unmatched = index.map { LaneTree.lookup(target, in: $0) == nil } ?? false
      } else {
        unmatched = true
      }
      let severity = SeverityKey(lane.severity)
      let dropped = dropsOutOfContractSeverity && lane.severity.known == nil
      for interval in lane.intervals {
        guard let start = CoreTime.seconds(interval.start), let end = CoreTime.seconds(interval.end), end > start
        else { continue }
        any = true
        guard end > windowStart, start < windowEnd, !dropped else { continue }
        buckets[severity, default: []].append(SwimInterval(
          laneID: lane.id, alertname: lane.alertname, severity: severity, target: lane.target,
          unmatched: unmatched, start: start, end: end))
      }
    }
    guard any else { return [] }

    var rows: [SeverityRow] = []
    for severity in rowOrder {
      let bucket = buckets[severity] ?? []
      if severity == .unknown && bucket.isEmpty { continue }
      let ordered = bucket.sorted(by: precedes)
      let status = ordered.isEmpty ? TargetStatus.ok.rawValue
        : (CoreIndirections.swimRow[severity.rawValue] ?? .unknown).rawValue
      rows.append(SeverityRow(severity: severity, subLanes: pack(ordered), ordered: ordered, rowStatus: status))
    }
    return rows
  }

  /// The text parts of an interval: its alert name, its target text (the lane label for an attributed target in
  /// the tree; `"unmatched target"`, plus `" (<ref>)"` when a target is present, for unmatched; else the canonical
  /// ref) and its bounds. The screen joins them and formats the times in estate time.
  public static func describe(_ interval: SwimInterval, tree: LaneTree?) -> (alertname: String, target: String, start: Date, end: Date) {
    let target: String
    if interval.unmatched {
      target = interval.target.map { "\(unmatchedTargetText) (\($0.canonicalRef))" } ?? unmatchedTargetText
    } else if let ref = interval.target {
      target = tree?.node(for: ref)?.label ?? ref.canonicalRef
    } else {
      target = unmatchedTargetText
    }
    return (interval.alertname, target, Date(timeIntervalSince1970: interval.start),
            Date(timeIntervalSince1970: interval.end))
  }

  /// Total order: start, then end, then lane id in code-unit order.
  static func precedes(_ a: SwimInterval, _ b: SwimInterval) -> Bool {
    if a.start != b.start { return a.start < b.start }
    if a.end != b.end { return a.end < b.end }
    return CodeUnitOrder.less(a.laneID, b.laneID)
  }

  /// Greedy first fit of sorted intervals into at most `maxSubLanes` half-open sub-lanes; one empty sub-lane for
  /// no intervals.
  static func pack(_ sorted: [SwimInterval]) -> [SubLane] {
    var lanes: [(intervals: [SwimInterval], end: Double, overflow: Int)] = []
    for interval in sorted {
      if let slot = lanes.firstIndex(where: { $0.end <= interval.start }) {
        lanes[slot].intervals.append(interval)
        lanes[slot].end = interval.end
      } else if lanes.count < SeverityRow.maxSubLanes {
        lanes.append(([interval], interval.end, 0))
      } else {
        let last = SeverityRow.maxSubLanes - 1
        lanes[last].intervals.append(interval)
        lanes[last].overflow += 1
        lanes[last].end = max(lanes[last].end, interval.end)
      }
    }
    if lanes.isEmpty { return [SubLane(index: 0, intervals: [], overflow: 0)] }
    return lanes.enumerated().map { SubLane(index: $0.offset, intervals: $0.element.intervals, overflow: $0.element.overflow) }
  }
}
