import Foundation
import PulseKit

/// Problem-first host order for the Timeline.
public enum ProblemOrder {
  /// Keys of hosts whose collapsed-lane alert evidence (own matched lanes plus every child service's) has an
  /// interval of severity critical, warning or unknown (info excluded) with `end > start` intersecting `window`
  /// (half-open). Only lanes with `matched` attribution and a target count; unknown attribution is unmatched.
  public static func problemHostKeys(_ tree: LaneTree, lanes: [AlertHistoryLane], window: DateInterval) -> Set<LaneKey> {
    let index = AttributedLanes(lanes)
    let start = window.start.timeIntervalSince1970
    let end = window.end.timeIntervalSince1970
    var out = Set<LaneKey>()
    for host in tree.hosts {
      let attributed = index.collapsed(host)
      let problem = attributed.contains { lane in
        LaneEvidence.severityRank(lane.severity) != nil && lane.intervals.contains { interval in
          guard let s = CoreTime.seconds(interval.start), let e = CoreTime.seconds(interval.end) else { return false }
          return e > s && s < end && e > start
        }
      }
      if problem { out.insert(host.id) }
    }
    return out
  }

  /// Stable partition: problem hosts first, model order kept within each part.
  public static func orderHosts(_ hosts: [LaneNode], problems: Set<LaneKey>) -> [LaneNode] {
    hosts.filter { problems.contains($0.id) } + hosts.filter { !problems.contains($0.id) }
  }

  /// The tree with its hosts in problem-first order.
  public static func apply(_ tree: LaneTree, lanes: [AlertHistoryLane], window: DateInterval) -> LaneTree {
    LaneTree(hosts: orderHosts(tree.hosts, problems: problemHostKeys(tree, lanes: lanes, window: window)),
             domains: tree.domains)
  }
}

/// The frozen host order: computed on the first alert payload after a `(range, pausedAt)` change, then kept across
/// live refreshes so lanes do not jump. A value type; the Timeline screen holds one in its state.
public struct HostOrderMemo: Sendable, Equatable {
  private var freezeKey: String?
  private var anchorFetchedAt: WireTimestamp?
  private var frozen: [LaneKey]?

  public init() {}

  /// - Parameters:
  ///   - tree: the current model-order tree.
  ///   - range, pausedAt: the freeze key; a change resets the memo.
  ///   - alertsFetchedAt: `fetchedAt` of the applied alert payload, `nil` while not loaded.
  ///   - lanes: that payload's lanes.
  ///   - window: the visible window.
  /// - Returns: hosts in frozen order, vanished keys dropped, new hosts appended in model order; model order while
  ///   nothing is frozen.
  public mutating func order(tree: LaneTree, range: RangeID, pausedAt: Date?, alertsFetchedAt: WireTimestamp?,
                             lanes: [AlertHistoryLane], window: DateInterval) -> [LaneNode] {
    let key = Self.freezeKey(range: range, pausedAt: pausedAt)
    if key != freezeKey {
      freezeKey = key
      anchorFetchedAt = nil
      frozen = nil
    }
    if anchorFetchedAt == nil, let fetchedAt = alertsFetchedAt {
      anchorFetchedAt = fetchedAt
      let problems = ProblemOrder.problemHostKeys(tree, lanes: lanes, window: window)
      frozen = ProblemOrder.orderHosts(tree.hosts, problems: problems).map(\.id)
    }
    guard let frozen else { return tree.hosts }
    var byKey: [LaneKey: LaneNode] = [:]
    for host in tree.hosts where byKey[host.id] == nil { byKey[host.id] = host }
    var placed = Set<LaneKey>()
    var result: [LaneNode] = []
    for key in frozen {
      guard let node = byKey[key], placed.insert(key).inserted else { continue }
      result.append(node)
    }
    for host in tree.hosts where placed.insert(host.id).inserted { result.append(host) }
    return result
  }

  /// `"<range>|<epoch seconds or live>"`.
  static func freezeKey(range: RangeID, pausedAt: Date?) -> String {
    "\(range.rawValue)|\(pausedAt.map { String($0.timeIntervalSince1970) } ?? "live")"
  }
}

/// Matched, targeted alert lanes keyed by target, built once per payload.
struct AttributedLanes {
  private let byTarget: [LaneKey: [AlertHistoryLane]]

  init(_ lanes: [AlertHistoryLane]) {
    var map: [LaneKey: [AlertHistoryLane]] = [:]
    for lane in lanes {
      guard lane.attribution.known == .matched, let target = lane.target else { continue }
      map[LaneKey(target), default: []].append(lane)
    }
    byTarget = map
  }

  /// The lanes attributed to `node` itself.
  func own(_ node: LaneNode) -> [AlertHistoryLane] { byTarget[node.id] ?? [] }

  /// A collapsed host's lanes: its own, then each child's in child order.
  func collapsed(_ node: LaneNode) -> [AlertHistoryLane] {
    own(node) + node.children.flatMap(own)
  }
}
