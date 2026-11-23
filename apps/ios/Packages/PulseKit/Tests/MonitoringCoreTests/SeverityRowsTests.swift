import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("SeverityRows groups alert intervals into packed severity rows")
struct SeverityRowsTests {
  typealias B = TimelineBuilders

  static let web = B.ref("host", "host:web01")
  static let window = B.window(1000, 2000)

  func rows(_ lanes: [AlertHistoryLane], tree: LaneTree? = B.tree()) -> [SeverityRow] {
    SeverityRows.build(lanes: B.payload(lanes), tree: tree, window: Self.window)
  }

  @Test("At most four sub-lanes; overflow is counted on the last")
  func subLaneCap() throws {
    let lanes = (0..<6).map { B.lane("l\($0)", target: Self.web, intervals: [(1100, 1500)]) }
    let critical = try #require(rows(lanes).first)
    #expect(critical.subLanes.count == SeverityRow.maxSubLanes)
    #expect(critical.subLanes.map(\.overflow) == [0, 0, 0, 2])
    #expect(critical.subLanes.last?.intervals.count == 3)
    #expect(critical.ordered.count == 6)
    #expect(critical.ordered.map(\.laneID) == ["l0", "l1", "l2", "l3", "l4", "l5"])
  }

  @Test("Non-overlapping intervals share a sub-lane (half-open)")
  func firstFit() throws {
    let lanes = [B.lane("a", target: Self.web, intervals: [(1100, 1200), (1200, 1300)]),
                 B.lane("b", target: Self.web, intervals: [(1150, 1250)])]
    let critical = try #require(rows(lanes).first)
    #expect(critical.subLanes.map { $0.intervals.map(\.start) } == [[1100, 1200], [1150]])
  }

  @Test("An empty row has one empty sub-lane and rowStatus ok; a row with intervals uses the swim-row table")
  func rowStatus() {
    let result = rows([B.lane("a", severity: "info", target: Self.web, intervals: [(1100, 1200)])])
    #expect(result.map(\.severity) == [.critical, .warning, .info])
    #expect(result.map(\.rowStatus) == ["ok", "ok", "unknown"])
    #expect(result[0].subLanes == [SubLane(index: 0, intervals: [], overflow: 0)])
    let critical = rows([B.lane("a", target: Self.web, intervals: [(1100, 1200)])])
    #expect(critical[0].rowStatus == "critical")
    let warning = rows([B.lane("a", severity: "warning", target: Self.web, intervals: [(1100, 1200)])])
    #expect(warning[1].rowStatus == "warning")
  }

  @Test("The unknown row appears only when an unknown interval intersects the window")
  func unknownRow() {
    #expect(rows([B.lane("a", severity: "unknown", target: Self.web, intervals: [(2100, 2200)])]).count == 3)
    let present = rows([B.lane("a", severity: "unknown", target: Self.web, intervals: [(1100, 1200)])])
    #expect(present.map(\.severity) == [.critical, .warning, .info, .unknown])
    #expect(present[3].rowStatus == "unknown")
    // An out-of-contract severity goes to the unknown row too.
    let page = rows([B.lane("a", severity: "page", target: Self.web, intervals: [(1100, 1200)])])
    #expect(page.last?.severity == .unknown)
    #expect(page.last?.ordered.count == 1)
  }

  @Test("Intervals are filtered, not truncated, and unparseable or empty ones skipped")
  func filtering() {
    let lane = AlertHistoryLane(
      alertname: "A", attribution: .known(.matched), id: "a",
      intervals: [B.interval(900, 1100), B.interval(1500, 1500), B.interval(2000, 2100),
                  StatusInterval(end: "nope", provenance: .known(.vmalert), start: B.iso(1100), state: .known(.firing))],
      labels: LaneLabels(alertname: "A", host: nil, instance: nil, service: nil, severity: "critical"),
      provenance: "vmalert", severity: .known(.critical), target: Self.web)
    let result = rows([lane])
    #expect(result[0].ordered.map { [$0.start, $0.end] } == [[900, 1100]])
  }

  @Test("No parseable interval gives []; outside-window intervals still give rows")
  func emptyPayload() throws {
    #expect(rows([]).isEmpty)
    let empty = try TimelineBuilders.fixture(.alertHistory, "empty", as: IntervalHistoryPayload.self)
    #expect(SeverityRows.build(lanes: empty, tree: nil, window: Self.window).isEmpty)
    #expect(rows([B.lane("a", target: Self.web, intervals: [(5000, 6000)])]).count == 3)
  }

  @Test("Unmatched: unmatched or unknown attribution, no target, or a target not in the tree")
  func unmatched() {
    let lanes = [
      B.lane("1", target: Self.web, intervals: [(1100, 1200)]),
      B.lane("2", attribution: "unmatched", target: Self.web, intervals: [(1110, 1200)]),
      B.lane("3", attribution: "future", target: Self.web, intervals: [(1120, 1200)]),
      B.lane("4", target: nil, intervals: [(1130, 1200)]),
      B.lane("5", target: B.ref("host", "host:absent"), intervals: [(1140, 1200)]),
      B.lane("6", target: B.ref("endpoint", "host:web01"), intervals: [(1150, 1200)]),
    ]
    #expect(rows(lanes)[0].ordered.map(\.unmatched) == [false, true, true, true, true, true])
    // Without a tree only attribution and target decide.
    #expect(rows(lanes, tree: nil)[0].ordered.map(\.unmatched) == [false, true, true, true, false, false])
  }

  @Test("Ordered by start, end, then lane id in code-unit order")
  func ordering() {
    let lanes = [B.lane("b", target: Self.web, intervals: [(1100, 1300)]),
                 B.lane("a", target: Self.web, intervals: [(1100, 1300)]),
                 B.lane("B", target: Self.web, intervals: [(1100, 1300)]),
                 B.lane("c", target: Self.web, intervals: [(1100, 1200), (1050, 1400)])]
    let ordered = rows(lanes)[0].ordered.map { "\($0.laneID)@\(Int($0.start))-\(Int($0.end))" }
    #expect(ordered == ["c@1050-1400", "c@1100-1200", "B@1100-1300", "a@1100-1300", "b@1100-1300"])
  }

  @Test("describe gives the lane label, the unmatched text or the canonical ref")
  func describe() {
    let tree = B.tree()
    func interval(_ target: TargetRef?, unmatched: Bool) -> SwimInterval {
      SwimInterval(laneID: "l", alertname: "DiskFull", severity: .critical, target: target, unmatched: unmatched,
                   start: 1000, end: 2000)
    }
    let matched = SeverityRows.describe(interval(Self.web, unmatched: false), tree: tree)
    #expect(matched.alertname == "DiskFull")
    #expect(matched.target == "web01")
    #expect(matched.start == Date(timeIntervalSince1970: 1000))
    #expect(matched.end == Date(timeIntervalSince1970: 2000))
    #expect(SeverityRows.describe(interval(Self.web, unmatched: false), tree: nil).target == "host:web01")
    #expect(SeverityRows.describe(interval(B.ref("endpoint", "dns:x"), unmatched: true), tree: tree).target
      == "unmatched target (endpoint:dns:x)")
    #expect(SeverityRows.describe(interval(nil, unmatched: true), tree: tree).target == "unmatched target")
    #expect(SeverityRows.describe(interval(nil, unmatched: false), tree: tree).target == "unmatched target")
  }

  @Test("SwimInterval.identity is unique within every row of every accepted alert-history fixture")
  func identityUnique() throws {
    let fixtures = try TimelineBuilders.historyAlertFixtures()
    #expect(!fixtures.isEmpty)
    let wide = B.window(0, 4_000_000_000)
    for (scenario, payload) in fixtures {
      for row in SeverityRows.build(lanes: payload, tree: nil, window: wide) {
        let identities = row.ordered.map(\.identity)
        #expect(Set(identities).count == identities.count, "\(scenario) \(row.severity)")
      }
    }
    let one = SwimInterval(laneID: "sha256:x", alertname: "A", severity: .info, target: nil, unmatched: true,
                           start: 1767225600, end: 1767225700)
    #expect(one.identity == "sha256:x|1767225600.0")
  }
}
