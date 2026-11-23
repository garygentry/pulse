import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("ProblemOrder and HostOrderMemo put problem hosts first and freeze the order")
struct ProblemOrderTests {
  typealias B = TimelineBuilders

  static let web = B.ref("host", "host:web01")
  static let nginx = B.ref("service", "svc:web01/nginx")
  static let db = B.ref("host", "host:db01")
  static let window = B.window(1000, 2000)

  func order(_ lanes: [AlertHistoryLane]) -> [String] {
    ProblemOrder.apply(B.tree(), lanes: lanes, window: Self.window).hosts.map(\.id.raw)
  }

  @Test("An info-only host is not ordered first; a critical one is")
  func infoNotProblem() {
    #expect(order([B.lane("a", severity: "info", target: Self.db, intervals: [(1100, 1200)])])
      == ["host:host:web01", "host:host:db01"])
    #expect(order([B.lane("a", severity: "critical", target: Self.db, intervals: [(1100, 1200)])])
      == ["host:host:db01", "host:host:web01"])
  }

  @Test("Unknown and out-of-contract severities count as problems")
  func unknownSeverityIsProblem() {
    #expect(order([B.lane("a", severity: "unknown", target: Self.db, intervals: [(1100, 1200)])]).first
      == "host:host:db01")
    #expect(order([B.lane("a", severity: "page", target: Self.db, intervals: [(1100, 1200)])]).first
      == "host:host:db01")
  }

  @Test("Unmatched and unknown attributions and targetless lanes are ignored")
  func unmatchedIgnored() {
    for attribution in ["unmatched", "future"] {
      #expect(order([B.lane("a", attribution: attribution, target: Self.db, intervals: [(1100, 1200)])]).first
        == "host:host:web01", "\(attribution)")
    }
    let keys = ProblemOrder.problemHostKeys(B.tree(), lanes: [B.lane("a", target: nil, intervals: [(1100, 1200)])],
                                            window: Self.window)
    #expect(keys.isEmpty)
  }

  @Test("A child service's lane makes its host a problem")
  func childCounts() {
    let keys = ProblemOrder.problemHostKeys(B.tree(), lanes: [B.lane("a", target: Self.nginx, intervals: [(1100, 1200)])],
                                            window: Self.window)
    #expect(keys == [LaneKey(Self.web)])
  }

  @Test("Only intervals with end > start intersecting the half-open window count")
  func windowIntersection() {
    for (bounds, expected) in [((2000.0, 2100.0), false), ((900.0, 1000.0), false), ((1500.0, 1500.0), false),
                               ((1999.0, 2100.0), true), ((900.0, 1001.0), true)] {
      let keys = ProblemOrder.problemHostKeys(B.tree(), lanes: [B.lane("a", target: Self.db, intervals: [bounds])],
                                              window: Self.window)
      #expect(keys.contains(LaneKey(Self.db)) == expected, "\(bounds)")
    }
  }

  @Test("orderHosts is a stable partition")
  func stablePartition() {
    let hosts = LaneTree.build(overview: OverviewBuilders.snapshot(hosts: ["a", "b", "c", "d"].map {
      OverviewBuilders.host($0)
    }), timeline: nil).hosts
    let problems: Set<LaneKey> = [hosts[3].id, hosts[1].id]
    #expect(ProblemOrder.orderHosts(hosts, problems: problems).map(\.name) == ["b", "d", "a", "c"])
  }

  // MARK: HostOrderMemo

  static func tree(_ names: [String]) -> LaneTree {
    LaneTree.build(overview: OverviewBuilders.snapshot(hosts: names.map { OverviewBuilders.host($0) }), timeline: nil)
  }

  static func critical(_ name: String) -> AlertHistoryLane {
    B.lane(name, target: B.ref("host", "host:" + name), intervals: [(1100, 1200)])
  }

  @Test("Model order while no alert payload has loaded")
  func memoModelOrderBeforeLoad() {
    var memo = HostOrderMemo()
    let hosts = memo.order(tree: Self.tree(["a", "b"]), range: .h1, pausedAt: nil, alertsFetchedAt: nil,
                           lanes: [Self.critical("b")], window: Self.window)
    #expect(hosts.map(\.name) == ["a", "b"])
  }

  @Test("The order is frozen across new payloads with the same key; new hosts append, vanished ones drop")
  func memoFreezes() {
    var memo = HostOrderMemo()
    let first = memo.order(tree: Self.tree(["a", "b", "c"]), range: .h1, pausedAt: nil, alertsFetchedAt: "t1",
                           lanes: [Self.critical("c")], window: Self.window)
    #expect(first.map(\.name) == ["c", "a", "b"])
    // A new payload where only `a` has a problem: the frozen order stays.
    let second = memo.order(tree: Self.tree(["a", "b", "c"]), range: .h1, pausedAt: nil, alertsFetchedAt: "t2",
                            lanes: [Self.critical("a")], window: Self.window)
    #expect(second.map(\.name) == ["c", "a", "b"])
    // `b` vanished, `d` is new.
    let third = memo.order(tree: Self.tree(["d", "a", "c"]), range: .h1, pausedAt: nil, alertsFetchedAt: "t3",
                           lanes: [Self.critical("a")], window: Self.window)
    #expect(third.map(\.name) == ["c", "a", "d"])
  }

  @Test("A range change and a pause reset the frozen order")
  func memoResets() {
    var memo = HostOrderMemo()
    let tree = Self.tree(["a", "b"])
    _ = memo.order(tree: tree, range: .h1, pausedAt: nil, alertsFetchedAt: "t1", lanes: [Self.critical("b")],
                   window: Self.window)
    let ranged = memo.order(tree: tree, range: .h6, pausedAt: nil, alertsFetchedAt: "t2",
                            lanes: [Self.critical("a")], window: Self.window)
    #expect(ranged.map(\.name) == ["a", "b"])
    let paused = memo.order(tree: tree, range: .h6, pausedAt: Date(timeIntervalSince1970: 1500),
                            alertsFetchedAt: "t3", lanes: [Self.critical("b")], window: Self.window)
    #expect(paused.map(\.name) == ["b", "a"])
    let moved = memo.order(tree: tree, range: .h6, pausedAt: Date(timeIntervalSince1970: 1600),
                           alertsFetchedAt: "t4", lanes: [Self.critical("a")], window: Self.window)
    #expect(moved.map(\.name) == ["a", "b"])
    // Resume (live) resets too.
    let live = memo.order(tree: tree, range: .h6, pausedAt: nil, alertsFetchedAt: "t5", lanes: [Self.critical("b")],
                          window: Self.window)
    #expect(live.map(\.name) == ["b", "a"])
  }

  @Test("After a key change the order waits for the first loaded payload")
  func memoWaitsForPayload() {
    var memo = HostOrderMemo()
    let tree = Self.tree(["a", "b"])
    _ = memo.order(tree: tree, range: .h1, pausedAt: nil, alertsFetchedAt: "t1", lanes: [Self.critical("b")],
                   window: Self.window)
    let loading = memo.order(tree: tree, range: .h6, pausedAt: nil, alertsFetchedAt: nil, lanes: [],
                             window: Self.window)
    #expect(loading.map(\.name) == ["a", "b"])
    #expect(HostOrderMemo.freezeKey(range: .h24, pausedAt: nil) == "24h|live")
  }
}
