import Foundation
import PulseKit

/// What a chart reads.
public enum ChartSource: Sendable, Hashable {
  /// `GET /api/history/target/:drilldownId/:queryId`.
  case target(drilldownID: String, query: TargetQueryID)
  /// `GET /api/history/alerts` (alert detail and the Timeline swimlane).
  case alerts
  /// `GET /api/history/checks/:endpoint`.
  case checks(endpoint: String)
  /// `GET /api/history/estate/:queryId`. Used only for the Timeline's no-data probe, never rendered as a chart.
  case estate(query: EstateQueryID)
}

/// One chart on a screen.
public struct ChartSpec: Sendable, Hashable, Identifiable {
  /// What the chart reads.
  public let source: ChartSource
  /// The ranges offered, from `HistoryRanges.offered` (unknown ranges dropped).
  public let offeredRanges: [RangeID]
  /// The range requested with no explicit choice: `nil` (server default) except `.h24` for alert history.
  public let defaultRange: RangeID?

  /// Memberwise; `id` and `failureKey` are computed.
  public init(source: ChartSource, offeredRanges: [RangeID], defaultRange: RangeID?) {
    self.source = source
    self.offeredRanges = offeredRanges
    self.defaultRange = defaultRange
  }

  /// Stable id: `"target:<query>:<drilldownId>"`, `"alerts"`, `"checks:<endpoint>"` or `"estate:<query>"`. Contains
  /// a drilldown id or endpoint, so it is never logged.
  public var id: String {
    switch source {
    case .target(let drilldownID, let query): "target:\(query.rawValue):\(drilldownID)"
    case .alerts: "alerts"
    case .checks(let endpoint): "checks:\(endpoint)"
    case .estate(let query): "estate:\(query.rawValue)"
    }
  }

  /// The read-failure source key: the query raw value (target and estate sources), `"alerts"` or `"checks"`.
  /// Holds no target identity, so it is safe to log.
  public var failureKey: String {
    switch source {
    case .target(_, let query): query.rawValue
    case .alerts: "alerts"
    case .checks: "checks"
    case .estate(let query): query.rawValue
    }
  }
}

/// The charts each screen shows.
public enum ChartSpecs {
  /// Host charts, in display order.
  static let hostQueries: [TargetQueryID] = [
    .hostCPUUtilization, .hostMemoryUtilization, .hostDiskUtilization, .hostLoad1m, .estateLiveness,
  ]
  /// Service charts on the service itself, in display order.
  static let serviceQueries: [TargetQueryID] = [.serviceDeepHealth, .serviceBackupAge]

  /// The charts target detail shows, each only when the timeline index lists the query for that target. A host gets
  /// CPU, memory, disk, load and liveness; a service gets deep health and backup age, then, for each index endpoint
  /// parented by the service (code-unit order by id), its check latency when that endpoint lists it. Unknown and
  /// non-target query ids are never charts. `defaultRange` is `nil` (the server default). No index → `[]`.
  public static func forTarget(_ key: TargetKey, timeline: TimelinePayload?) -> [ChartSpec] {
    guard let timeline else { return [] }
    let kind: TargetKind = key.kind == .host ? .host : .service
    guard let entry = timeline.targets.first(where: { $0.target.id == key.id && $0.target.kind.known == kind })
    else { return [] }
    let queries = key.kind == .host ? hostQueries : serviceQueries
    var specs = queries.filter { lists(entry, $0) }.map { query in
      spec(.target(drilldownID: key.id, query: query), timeline: timeline)
    }
    guard key.kind == .service else { return specs }
    let parent = TargetRef(id: key.id, kind: .known(.service))
    var seen = Set<String>()
    let endpoints = timeline.targets
      .filter { $0.target.kind.known == .endpoint && $0.parent == parent }
      .filter { seen.insert($0.target.id).inserted }
      .sorted { CodeUnitOrder.less($0.target.id, $1.target.id) }
    for endpoint in endpoints where lists(endpoint, .endpointCheckLatency) {
      specs.append(spec(.target(drilldownID: endpoint.target.id, query: .endpointCheckLatency), timeline: timeline))
    }
    return specs
  }

  /// Alert detail and the Timeline swimlane: alert history with a 24-hour default range.
  public static func alertHistory(timeline: TimelinePayload?) -> ChartSpec {
    ChartSpec(source: .alerts, offeredRanges: HistoryRanges.offered(for: .alerts, timeline: timeline),
              defaultRange: .h24)
  }

  private static func spec(_ source: ChartSource, timeline: TimelinePayload) -> ChartSpec {
    ChartSpec(source: source, offeredRanges: HistoryRanges.offered(for: source, timeline: timeline), defaultRange: nil)
  }

  /// `true` when the index entry lists `query` (compared by raw value).
  private static func lists(_ entry: TimelineTarget, _ query: TargetQueryID) -> Bool {
    entry.queryIds.contains { $0.rawValue == query.rawValue }
  }
}
