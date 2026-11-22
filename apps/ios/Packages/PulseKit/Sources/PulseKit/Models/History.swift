// History reads: estate and target series, alert intervals, endpoint check history.

/// Estate and target history (`GET /api/history/estate/:queryId`, `GET /api/history/target/:drilldownId/:queryId`).
public struct HistoryPayload: Codable, Sendable, Equatable {
  public let effectiveStepSeconds: Double
  public let fetchedAt: WireTimestamp
  public let queryId: OpenEnum<QueryID>
  public let range: OpenEnum<RangeID>
  public let series: [HistorySeries]
  public let stale: Bool
  public let target: TargetRef?
  public let unit: OpenEnum<MetricUnit>

  public init(effectiveStepSeconds: Double, fetchedAt: WireTimestamp, queryId: OpenEnum<QueryID>, range: OpenEnum<RangeID>, series: [HistorySeries], stale: Bool, target: TargetRef?, unit: OpenEnum<MetricUnit>) {
    self.effectiveStepSeconds = effectiveStepSeconds
    self.fetchedAt = fetchedAt
    self.queryId = queryId
    self.range = range
    self.series = series
    self.stale = stale
    self.target = target
    self.unit = unit
  }
}

/// One labelled series.
public struct HistorySeries: Codable, Sendable, Equatable {
  public let labels: [String: String]
  public let points: [HistoryPoint]

  public init(labels: [String: String], points: [HistoryPoint]) {
    self.labels = labels
    self.points = points
  }
}

/// A `[timestamp, value]` tuple, decoded from an array of exactly two elements; `value` may be `null`.
public struct HistoryPoint: Codable, Sendable, Equatable {
  /// Slot 0, a number (Unix seconds).
  public let t: Double
  /// Slot 1, a number or `null`.
  public let v: Double?

  public init(t: Double, v: Double?) {
    self.t = t
    self.v = v
  }

  public init(from decoder: any Decoder) throws {
    var c = try decoder.unkeyedContainer()
    if let count = c.count, count != 2 {
      throw DecodingError.dataCorruptedError(in: c, debugDescription: "expected a [timestamp, value] pair, got \(count) elements")
    }
    t = try c.decode(Double.self)
    v = try c.decodeNil() ? nil : c.decode(Double.self)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.unkeyedContainer()
    try c.encode(t)
    if let v { try c.encode(v) } else { try c.encodeNil() }
  }
}

/// `GET /api/history/alerts`.
public struct IntervalHistoryPayload: Codable, Sendable, Equatable {
  public let effectiveStepSeconds: Double
  public let fetchedAt: WireTimestamp
  public let lanes: [AlertHistoryLane]
  /// Constant `alert-intervals`.
  public let operation: String
  public let range: OpenEnum<RangeID>
  public let stale: Bool
  public let target: TargetRef?
  /// Constant `state`.
  public let unit: String

  public init(effectiveStepSeconds: Double, fetchedAt: WireTimestamp, lanes: [AlertHistoryLane], operation: String, range: OpenEnum<RangeID>, stale: Bool, target: TargetRef?, unit: String) {
    self.effectiveStepSeconds = effectiveStepSeconds
    self.fetchedAt = fetchedAt
    self.lanes = lanes
    self.operation = operation
    self.range = range
    self.stale = stale
    self.target = target
    self.unit = unit
  }
}

/// One alert's lane of intervals.
public struct AlertHistoryLane: Codable, Sendable, Equatable {
  public let alertname: String
  public let attribution: OpenEnum<Attribution>
  public let id: String
  public let intervals: [StatusInterval]
  public let labels: LaneLabels
  /// Constant `vmalert`.
  public let provenance: String
  public let severity: OpenEnum<HistorySeverity>
  public let target: TargetRef?

  public init(alertname: String, attribution: OpenEnum<Attribution>, id: String, intervals: [StatusInterval], labels: LaneLabels, provenance: String, severity: OpenEnum<HistorySeverity>, target: TargetRef?) {
    self.alertname = alertname
    self.attribution = attribution
    self.id = id
    self.intervals = intervals
    self.labels = labels
    self.provenance = provenance
    self.severity = severity
    self.target = target
  }
}

/// The labels a lane is keyed by.
public struct LaneLabels: Codable, Sendable, Equatable, Hashable {
  public let alertname: String?
  public let host: String?
  public let instance: String?
  public let service: String?
  public let severity: String?

  public init(alertname: String?, host: String?, instance: String?, service: String?, severity: String?) {
    self.alertname = alertname
    self.host = host
    self.instance = instance
    self.service = service
    self.severity = severity
  }
}

/// A state interval (lane intervals and endpoint incidents).
public struct StatusInterval: Codable, Sendable, Equatable {
  public let end: WireTimestamp
  public let provenance: OpenEnum<IntervalProvenance>
  public let start: WireTimestamp
  public let state: OpenEnum<IntervalState>

  public init(end: WireTimestamp, provenance: OpenEnum<IntervalProvenance>, start: WireTimestamp, state: OpenEnum<IntervalState>) {
    self.end = end
    self.provenance = provenance
    self.start = start
    self.state = state
  }
}

/// `GET /api/history/checks/:endpoint`.
public struct EndpointHistoryPayload: Codable, Sendable, Equatable {
  public let effectiveStepSeconds: Double?
  public let endpoint: String
  public let fetchedAt: WireTimestamp
  public let incidents: [StatusInterval]
  /// Constant `endpoint-history`.
  public let operation: String
  /// Constant `gatus`.
  public let provenance: String
  public let range: OpenEnum<RangeID>
  public let results: [EndpointHistoryResult]
  public let stale: Bool
  public let target: TargetRef?
  /// Constant `milliseconds`.
  public let unit: String

  public init(effectiveStepSeconds: Double?, endpoint: String, fetchedAt: WireTimestamp, incidents: [StatusInterval], operation: String, provenance: String, range: OpenEnum<RangeID>, results: [EndpointHistoryResult], stale: Bool, target: TargetRef?, unit: String) {
    self.effectiveStepSeconds = effectiveStepSeconds
    self.endpoint = endpoint
    self.fetchedAt = fetchedAt
    self.incidents = incidents
    self.operation = operation
    self.provenance = provenance
    self.range = range
    self.results = results
    self.stale = stale
    self.target = target
    self.unit = unit
  }
}

/// One check result.
public struct EndpointHistoryResult: Codable, Sendable, Equatable {
  public let durationMs: Double?
  public let success: Bool
  public let timestamp: WireTimestamp

  public init(durationMs: Double?, success: Bool, timestamp: WireTimestamp) {
    self.durationMs = durationMs
    self.success = success
    self.timestamp = timestamp
  }
}
