import Foundation
import PulseKit

/// The history ranges a chart may offer.
public enum HistoryRanges {
  /// - `.target(drilldownID, _)`: the first index target whose `target.id == drilldownID` (any kind);
  /// - `.alerts`: `timeline.alertHistory.ranges`;
  /// - `.checks(endpoint)`: the index target with kind endpoint and that id;
  /// - `.estate`: none (the probe is never a chart).
  /// Unknown and duplicate ranges are dropped; index order is kept. `[]` with no index or no index entry.
  public static func offered(for source: ChartSource, timeline: TimelinePayload?) -> [RangeID] {
    guard let timeline else { return [] }
    let raw: [OpenEnum<RangeID>]
    switch source {
    case .target(let drilldownID, _):
      raw = timeline.targets.first { $0.target.id == drilldownID }?.ranges ?? []
    case .alerts:
      raw = timeline.alertHistory.ranges
    case .checks(let endpoint):
      raw = timeline.targets.first { $0.target.kind.known == .endpoint && $0.target.id == endpoint }?.ranges ?? []
    case .estate:
      raw = []
    }
    var result: [RangeID] = []
    for value in raw {
      if let range = value.known, !result.contains(range) { result.append(range) }
    }
    return result
  }
}
