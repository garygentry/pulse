// `GET /api/timeline`.

/// `GET /api/timeline`.
public struct TimelinePayload: Codable, Sendable, Equatable {
  public let alertHistory: TimelineAlertHistory
  public let checkHistory: TimelineCheckHistory
  public let domains: [TimelineDomain]
  public let generatedAt: WireTimestamp
  public let targets: [TimelineTarget]

  public init(alertHistory: TimelineAlertHistory, checkHistory: TimelineCheckHistory, domains: [TimelineDomain], generatedAt: WireTimestamp, targets: [TimelineTarget]) {
    self.alertHistory = alertHistory
    self.checkHistory = checkHistory
    self.domains = domains
    self.generatedAt = generatedAt
    self.targets = targets
  }
}

/// What alert history is available.
public struct TimelineAlertHistory: Codable, Sendable, Equatable {
  /// Constant `vmalert`.
  public let provenance: String
  public let ranges: [OpenEnum<RangeID>]

  public init(provenance: String, ranges: [OpenEnum<RangeID>]) {
    self.provenance = provenance
    self.ranges = ranges
  }
}

/// What check history is available.
public struct TimelineCheckHistory: Codable, Sendable, Equatable {
  public let endpoints: [String]
  /// Constant `gatus`.
  public let provenance: String

  public init(endpoints: [String], provenance: String) {
    self.endpoints = endpoints
    self.provenance = provenance
  }
}

/// A domain and its check endpoint.
public struct TimelineDomain: Codable, Sendable, Equatable {
  public let domain: String
  public let endpoint: String

  public init(domain: String, endpoint: String) {
    self.domain = domain
    self.endpoint = endpoint
  }
}

/// A target with history.
public struct TimelineTarget: Codable, Sendable, Equatable {
  public let name: String
  public let parent: TargetRef?
  public let queryIds: [OpenEnum<QueryID>]
  public let ranges: [OpenEnum<RangeID>]
  public let target: TargetRef

  public init(name: String, parent: TargetRef?, queryIds: [OpenEnum<QueryID>], ranges: [OpenEnum<RangeID>], target: TargetRef) {
    self.name = name
    self.parent = parent
    self.queryIds = queryIds
    self.ranges = ranges
    self.target = target
  }
}
