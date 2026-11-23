import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

// MARK: Timeline and indirections

extension WebParityTests {
  /// The web keeps the index's raw query ids and ranges; the app drops unknown values and duplicates, so the
  /// expected lists are reduced by that rule before comparing. Every other field is compared for equality.
  @Test(arguments: ParityCorpus.cases("laneTree"))
  func laneTree(_ c: ParityCase) throws {
    let overview = try #require(try ParityInputs.part(c.input, "overview", as: OverviewSnapshotV2.self))
    let timeline = try ParityInputs.part(c.input, "timeline", as: TimelinePayload.self)
    let expected = try c.expected.decode(ParityLaneTree.self)
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    let hosts = tree.hosts.map(ParityLane.init)
    let domains = tree.domains.map(\.endpoint)
    #expect(hosts == expected.hosts.map { $0.reducedToKnown() }, "\(c)")
    #expect(domains == expected.domains, "\(c)")
  }

  @Test(arguments: ParityCorpus.cases("problemHosts"))
  func problemHosts(_ c: ParityCase) throws {
    let overview = try #require(try ParityInputs.part(c.input, "overview", as: OverviewSnapshotV2.self))
    let timeline = try ParityInputs.part(c.input, "timeline", as: TimelinePayload.self)
    let history = try #require(try ParityInputs.part(c.input, "history", as: IntervalHistoryPayload.self))
    let window = try Self.window(c.args)
    let expected = try c.expected.decode(ParityProblemHosts.self)
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    let problems = ProblemOrder.problemHostKeys(tree, lanes: history.lanes, window: window).map(\.raw)
      .sorted(by: CodeUnitOrder.less)
    let ordered = ProblemOrder.apply(tree, lanes: history.lanes, window: window).hosts.map(\.id.raw)
    #expect(problems == expected.problems, "\(c)")
    #expect(ordered == expected.ordered, "\(c)")
  }

  /// Two documented differences. The web treats only the raw attribution `"unmatched"` as unmatched; the app
  /// resolves an attribution outside the contract through its fallback (unmatched), so those intervals' `unmatched`
  /// flag is asserted true instead of compared. The web drops a lane whose severity is outside the contract; the app sends it to the unknown row (the
  /// contract's `history-severity` fallback). The web's rows are reproduced exactly with those lanes dropped, and
  /// the app's rows are asserted to differ only by them landing in the unknown row.
  @Test(arguments: ParityCorpus.cases("severityRows"))
  func severityRows(_ c: ParityCase) throws {
    let history: IntervalHistoryPayload
    let parts: ParityInput
    if case .inline = c.input {
      history = try ParityInputs.payload(c.input, as: IntervalHistoryPayload.self)
      parts = .fixtures(try #require(c.args["parts"]).decode([String: ParityFixtureRef?].self))
    } else {
      history = try #require(try ParityInputs.part(c.input, "history", as: IntervalHistoryPayload.self))
      parts = c.input
    }
    let overview = try #require(try ParityInputs.part(parts, "overview", as: OverviewSnapshotV2.self))
    let timeline = try ParityInputs.part(parts, "timeline", as: TimelinePayload.self)
    let window = try Self.window(c.args)
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    let expected = try c.expected.decode([ParityRow].self)
    let unknownAttribution = Set(history.lanes.filter { $0.attribution.known == nil }.map(\.id))

    let webMode = SeverityRows.build(lanes: history, tree: tree, window: window, dropsOutOfContractSeverity: true)
    #expect(webMode.count == expected.count, "\(c)")
    for (row, pinned) in zip(webMode, expected) {
      #expect(row.severity.rawValue == pinned.severity, "\(c)")
      #expect(row.rowStatus == pinned.rowStatus, "\(c) \(pinned.severity)")
      #expect(row.subLanes.map(ParitySubLane.init) == pinned.subLanes, "\(c) \(pinned.severity)")
      let projected = row.ordered.map(ParitySwim.init)
      #expect(projected.count == pinned.ordered.count, "\(c) \(pinned.severity)")
      let head = Array(projected.prefix(pinned.ordered.head.count))
      #expect(head.map { $0.ignoringUnmatched(in: unknownAttribution) }
        == pinned.ordered.head.map { $0.ignoringUnmatched(in: unknownAttribution) }, "\(c) \(pinned.severity)")
      // The attribution difference: an unknown attribution resolves to unmatched in the app.
      for interval in row.ordered where unknownAttribution.contains(interval.laneID) {
        #expect(interval.unmatched, "\(c) \(interval.laneID)")
      }
    }

    // E-9: out-of-contract severities move to the unknown row; nothing else changes.
    let app = SeverityRows.build(lanes: history, tree: tree, window: window)
    let start = window.start.timeIntervalSince1970, end = window.end.timeIntervalSince1970
    let moved = history.lanes.filter { $0.severity.known == nil }.flatMap(\.intervals).filter { interval in
      guard let s = CoreTime.seconds(interval.start), let e = CoreTime.seconds(interval.end) else { return false }
      return e > s && e > start && s < end
    }.count
    let appKnown = app.filter { $0.severity != .unknown }
    let webKnown = webMode.filter { $0.severity != .unknown }
    #expect(appKnown == webKnown, "\(c)")
    let appUnknown = app.first { $0.severity == .unknown }?.ordered.count ?? 0
    let webUnknown = webMode.first { $0.severity == .unknown }?.ordered.count ?? 0
    #expect(appUnknown == webUnknown + moved, "\(c)")
  }

  @Test(arguments: ParityCorpus.cases("indirections"))
  func indirections(_ c: ParityCase) throws {
    let tables: [String: [String: TargetStatus]] = [
      "COVERAGE_STATUS": CoreIndirections.coverage,
      "DIFF_STATUS": CoreIndirections.declaredScrape,
      "SWIM_ROW_STATUS": CoreIndirections.swimRow,
    ]
    let table = try #require(tables[c.id], "no internal copy for \(c.id)")
    let expected = try c.expected.decode([String: String].self)
    let app = table.mapValues(\.rawValue)
    #expect(app == expected, "\(c)")
    for value in expected.values { #expect(TargetStatus(rawValue: value) != nil, "\(c) \(value)") }
  }

  /// `args.window` (epoch seconds) as a `DateInterval`.
  /// The app's Timeline route keys (`range`, `sel`) are a subset of the web's; the app uses no `end`/`zoom`.
  /// `outside` cases equal `TimelineWindow.outsideHistory(now:)` (epoch-second arguments).
  @Test(arguments: ParityCorpus.cases("timelineRoutes"))
  func timelineRoutes(_ c: ParityCase) throws {
    if c.id == "keys" {
      let keys = try c.expected.decode([String: String].self)
      let grammarKeys = MonitoringRouteGrammar.canonicalKeys(for: MonitoringRouteGrammar.Path.timeline)
      #expect(grammarKeys == [MonitoringRouteGrammar.Key.range, MonitoringRouteGrammar.Key.sel], "\(c)")
      for key in grammarKeys {
        #expect(keys[key] == key, "\(c) key \(key)")
      }
      // The web's ranges (every `outside` case's range) are exactly the grammar's `range` values.
      let ranges = Set(ParityCorpus.cases("timelineRoutes").compactMap { try? $0.args["range"]?.decode(String.self) })
      #expect(ranges == Set(RangeID.allCases.map(\.rawValue)), "\(c) ranges")
      for range in RangeID.allCases {
        let parsed = MonitoringRouteGrammar.parse(path: "timeline", params: ["range": range.rawValue])
        #expect(parsed == .success(.timeline(range: range, selected: nil)), "\(c) \(range)")
      }
      return
    }
    let rangeRaw = try #require(c.args["range"]).decode(String.self)
    let range = try #require(RangeID(rawValue: rangeRaw))
    let now = Date(timeIntervalSince1970: try #require(c.args["now"]).decode(Double.self))
    let endSeconds = try #require(c.args["end"]).decode(Double?.self)
    let window = TimelineWindow(range: range, end: endSeconds.map(Date.init(timeIntervalSince1970:)))
    let expected = try #require(c.expected["outside"]).decode(Bool.self)
    let outside = window.outsideHistory(now: now)
    #expect(outside == expected, "\(c)")
  }

  /// `rangeMs`: every range's duration equals the web's RANGE_MS. Lane cases: for each alert of the alerts fixture,
  /// the own lanes equal `isAlertOwnLane` and the full order equals `buildLanes`. The key is built as alert detail
  /// builds it (target from `historyRef?.target`), for every alert, as the web runs its predicate for every alert.
  @Test(arguments: ParityCorpus.cases("alertLanes"))
  func alertLanes(_ c: ParityCase) throws {
    if c.id == "rangeMs" {
      let expected = try c.expected.decode([String: Int64].self)
      #expect(Set(expected.keys) == Set(RangeID.allCases.map(\.rawValue)), "\(c)")
      for range in RangeID.allCases {
        let duration = TimelineWindow.duration(of: range)
        let expectedMs = try #require(expected[range.rawValue])
        #expect(duration == .milliseconds(expectedMs), "\(c) \(range.rawValue)")
      }
      return
    }
    let fingerprint = try #require(c.args["fingerprint"]).decode(String.self)
    let alerts = try #require(try ParityInputs.part(c.input, "alerts", as: AlertsPayload.self))
    let history = try #require(try ParityInputs.part(c.input, "history", as: IntervalHistoryPayload.self))
    let alert = try #require(alerts.alerts.first { $0.fingerprint == fingerprint })
    let key = AlertLaneKey(
      alertname: alert.name, target: alert.historyRef?.target,
      labels: LaneLabels(alertname: alert.name, host: alert.labels["host"], instance: alert.labels["instance"],
                         service: alert.labels["service"], severity: alert.severity))
    let expectedOwn = try #require(c.expected["ownLaneIds"]).decode([String].self)
    let expectedOrdered = try #require(c.expected["orderedLaneIds"]).decode([String].self)
    let match = AlertLaneMatching.lanes(for: key, in: history)
    let own: [String]
    switch match {
    case .none: own = []
    case .lanes(let lanes): own = lanes.map(\.id)
    }
    let ordered = AlertLaneMatching.ordered(history, for: key).map(\.id)
    #expect(own == expectedOwn, "\(c)")
    #expect(ordered == expectedOrdered, "\(c)")
  }

  static func window(_ args: ParityJSON) throws -> DateInterval {
    let window = try #require(args["window"])
    let start = try #require(window["start"]).decode(Double.self)
    let end = try #require(window["end"]).decode(Double.self)
    return DateInterval(start: Date(timeIntervalSince1970: start), end: Date(timeIntervalSince1970: end))
  }
}

/// The web's `laneTree` projection.
struct ParityLaneTree: Decodable {
  let hosts: [ParityLane]
  let domains: [String]
}

struct ParityLane: Decodable, Equatable {
  let key: String
  let label: String
  let name: String
  let hostName: String?
  let endpoints: [String]
  let queryIds: [String]
  let ranges: [String]
  let grafanaUrl: String?
  let status: String
  let suppressed: Bool
  let children: [ParityLane]

  init(_ node: LaneNode) {
    key = node.id.raw
    label = node.label
    name = node.name
    hostName = node.hostName
    endpoints = node.endpoints
    queryIds = node.queryIds.map(\.rawValue)
    ranges = node.ranges.map(\.rawValue)
    grafanaUrl = node.grafanaURL
    status = node.status.rawValue
    suppressed = node.suppressed
    children = node.children.map(ParityLane.init)
  }

  private init(_ other: ParityLane, queryIds: [String], ranges: [String], children: [ParityLane]) {
    key = other.key
    label = other.label
    name = other.name
    hostName = other.hostName
    endpoints = other.endpoints
    self.queryIds = queryIds
    self.ranges = ranges
    grafanaUrl = other.grafanaUrl
    status = other.status
    suppressed = other.suppressed
    self.children = children
  }

  /// Unknown and duplicate query ids and ranges removed (the app's rule).
  func reducedToKnown() -> ParityLane {
    func reduce(_ values: [String], _ known: (String) -> Bool) -> [String] {
      var seen = Set<String>()
      return values.filter { known($0) && seen.insert($0).inserted }
    }
    return ParityLane(self, queryIds: reduce(queryIds) { QueryID(rawValue: $0) != nil },
                      ranges: reduce(ranges) { RangeID(rawValue: $0) != nil },
                      children: children.map { $0.reducedToKnown() })
  }
}

struct ParityProblemHosts: Decodable {
  let ordered: [String]
  let problems: [String]
}

/// The web's interval projection.
struct ParitySwim: Decodable, Equatable {
  let laneId: String
  let start: Double
  let end: Double
  let unmatched: Bool

  init(_ interval: SwimInterval) {
    laneId = interval.laneID
    start = interval.start
    end = interval.end
    unmatched = interval.unmatched
  }

  private init(laneId: String, start: Double, end: Double, unmatched: Bool) {
    self.laneId = laneId
    self.start = start
    self.end = end
    self.unmatched = unmatched
  }

  /// `unmatched` cleared for intervals of `lanes`, so they compare on bounds and lane only.
  func ignoringUnmatched(in lanes: Set<String>) -> ParitySwim {
    lanes.contains(laneId) ? ParitySwim(laneId: laneId, start: start, end: end, unmatched: false) : self
  }
}

struct ParitySubLane: Decodable, Equatable {
  let index: Int
  let intervalCount: Int
  let overflow: Int

  init(_ sub: SubLane) {
    index = sub.index
    intervalCount = sub.intervals.count
    overflow = sub.overflow
  }
}

/// An interval list stored in full or, when long, as `{count, head}`.
struct ParitySwimList: Decodable {
  let count: Int
  let head: [ParitySwim]

  private enum CodingKeys: String, CodingKey { case count, head }

  init(from decoder: any Decoder) throws {
    if let list = try? [ParitySwim](from: decoder) {
      count = list.count
      head = list
    } else {
      let container = try decoder.container(keyedBy: CodingKeys.self)
      count = try container.decode(Int.self, forKey: .count)
      head = try container.decode([ParitySwim].self, forKey: .head)
    }
  }
}

struct ParityRow: Decodable {
  let severity: String
  let rowStatus: String
  let subLanes: [ParitySubLane]
  let ordered: ParitySwimList
}
