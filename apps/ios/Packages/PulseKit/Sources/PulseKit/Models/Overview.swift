// `GET /api/overview`.

/// `GET /api/overview`.
public struct OverviewSnapshotV2: Codable, Sendable, Equatable {
  public let alertCounts: AlertCounts
  public let alerts: [OverviewAlertSummary]
  public let appVersion: String
  public let coverage: AvailabilitySection<CoverageSummary>
  public let engine: AvailabilitySection<EngineOverviewSummary>
  public let estate: OverviewEstate
  public let generatedAt: WireTimestamp
  public let hosts: [HostStatus]
  public let recentChecks: [CheckSummary]
  public let signals: [LiveSignal]
  public let sources: OverviewSources

  public init(alertCounts: AlertCounts, alerts: [OverviewAlertSummary], appVersion: String, coverage: AvailabilitySection<CoverageSummary>, engine: AvailabilitySection<EngineOverviewSummary>, estate: OverviewEstate, generatedAt: WireTimestamp, hosts: [HostStatus], recentChecks: [CheckSummary], signals: [LiveSignal], sources: OverviewSources) {
    self.alertCounts = alertCounts
    self.alerts = alerts
    self.appVersion = appVersion
    self.coverage = coverage
    self.engine = engine
    self.estate = estate
    self.generatedAt = generatedAt
    self.hosts = hosts
    self.recentChecks = recentChecks
    self.signals = signals
    self.sources = sources
  }
}

/// Alert totals by state.
public struct AlertCounts: Codable, Sendable, Equatable {
  public let firing: Int
  public let inhibited: Int
  public let silenced: Int

  public init(firing: Int, inhibited: Int, silenced: Int) {
    self.firing = firing
    self.inhibited = inhibited
    self.silenced = silenced
  }
}

/// An alert as summarised in the overview.
public struct OverviewAlertSummary: Codable, Sendable, Equatable {
  /// Constant `true` when present.
  public let acked: Bool?
  public let fingerprint: String
  public let name: String
  public let severity: OpenEnum<OverviewSeverity>
  public let startsAt: WireTimestamp
  public let summary: String?
  public let target: TargetRef?

  public init(acked: Bool?, fingerprint: String, name: String, severity: OpenEnum<OverviewSeverity>, startsAt: WireTimestamp, summary: String?, target: TargetRef?) {
    self.acked = acked
    self.fingerprint = fingerprint
    self.name = name
    self.severity = severity
    self.startsAt = startsAt
    self.summary = summary
    self.target = target
  }
}

/// Coverage totals.
public struct CoverageSummary: Codable, Sendable, Equatable {
  public let covered: Int
  public let extras: Int
  public let gaps: Int

  public init(covered: Int, extras: Int, gaps: Int) {
    self.covered = covered
    self.extras = extras
    self.gaps = gaps
  }
}

/// The engine's overall state.
public struct EngineOverviewSummary: Codable, Sendable, Equatable {
  public let ok: Bool
  public let problems: [String]?

  public init(ok: Bool, problems: [String]?) {
    self.ok = ok
    self.problems = problems
  }
}

/// The estate header as shown in the overview.
public struct OverviewEstate: Codable, Sendable, Equatable {
  public let name: String
  public let timezone: String
  public let tzFallback: Bool

  public init(name: String, timezone: String, tzFallback: Bool) {
    self.name = name
    self.timezone = timezone
    self.tzFallback = tzFallback
  }
}

/// A check result on a host or service.
public struct OverviewCheckResult: Codable, Sendable, Equatable {
  public let endpoint: String
  public let lastEvaluatedAt: WireTimestamp
  public let responseTimeMs: Double?
  public let success: Bool

  public init(endpoint: String, lastEvaluatedAt: WireTimestamp, responseTimeMs: Double?, success: Bool) {
    self.endpoint = endpoint
    self.lastEvaluatedAt = lastEvaluatedAt
    self.responseTimeMs = responseTimeMs
    self.success = success
  }
}

/// A status plus the availability it was derived from.
public struct TargetStatusEvidence: Codable, Sendable, Equatable {
  public let availability: DataAvailability
  public let status: OpenEnum<TargetStatus>

  public init(availability: DataAvailability, status: OpenEnum<TargetStatus>) {
    self.availability = availability
    self.status = status
  }
}

/// A host in the overview.
public struct HostStatus: Codable, Sendable, Equatable {
  public let activeAlerts: [OverviewAlertSummary]
  public let addresses: [String]
  public let checks: [OverviewCheckResult]
  public let collectionClass: OpenEnum<CollectionClass>
  public let drilldownId: String
  public let grafana: GrafanaLink?
  public let live: Bool?
  public let name: String
  public let rollup: OpenEnum<TargetStatus>
  public let rollupEvidence: TargetStatusEvidence
  public let services: [ServiceStatus]
  public let status: OpenEnum<TargetStatus>
  public let statusEvidence: TargetStatusEvidence
  public let suppressed: OverviewSuppression?

  public init(activeAlerts: [OverviewAlertSummary], addresses: [String], checks: [OverviewCheckResult], collectionClass: OpenEnum<CollectionClass>, drilldownId: String, grafana: GrafanaLink?, live: Bool?, name: String, rollup: OpenEnum<TargetStatus>, rollupEvidence: TargetStatusEvidence, services: [ServiceStatus], status: OpenEnum<TargetStatus>, statusEvidence: TargetStatusEvidence, suppressed: OverviewSuppression?) {
    self.activeAlerts = activeAlerts
    self.addresses = addresses
    self.checks = checks
    self.collectionClass = collectionClass
    self.drilldownId = drilldownId
    self.grafana = grafana
    self.live = live
    self.name = name
    self.rollup = rollup
    self.rollupEvidence = rollupEvidence
    self.services = services
    self.status = status
    self.statusEvidence = statusEvidence
    self.suppressed = suppressed
  }
}

/// A service in the overview.
public struct ServiceStatus: Codable, Sendable, Equatable {
  public let activeAlerts: [OverviewAlertSummary]
  public let checks: [OverviewCheckResult]
  public let deepHealth: Bool
  public let drilldownId: String
  public let grafana: GrafanaLink?
  public let host: String
  public let ingressUrl: String?
  public let live: Bool?
  public let managed: Bool
  public let name: String
  public let status: OpenEnum<TargetStatus>
  public let statusEvidence: TargetStatusEvidence
  public let suppressed: OverviewSuppression?

  public init(activeAlerts: [OverviewAlertSummary], checks: [OverviewCheckResult], deepHealth: Bool, drilldownId: String, grafana: GrafanaLink?, host: String, ingressUrl: String?, live: Bool?, managed: Bool, name: String, status: OpenEnum<TargetStatus>, statusEvidence: TargetStatusEvidence, suppressed: OverviewSuppression?) {
    self.activeAlerts = activeAlerts
    self.checks = checks
    self.deepHealth = deepHealth
    self.drilldownId = drilldownId
    self.grafana = grafana
    self.host = host
    self.ingressUrl = ingressUrl
    self.live = live
    self.managed = managed
    self.name = name
    self.status = status
    self.statusEvidence = statusEvidence
    self.suppressed = suppressed
  }
}

/// A recent check (`recentChecks[]`).
public struct CheckSummary: Codable, Sendable, Equatable {
  public let durationMs: Double?
  public let endpoint: String
  public let observedAt: WireTimestamp?
  public let success: Bool?
  public let target: TargetRef?

  public init(durationMs: Double?, endpoint: String, observedAt: WireTimestamp?, success: Bool?, target: TargetRef?) {
    self.durationMs = durationMs
    self.endpoint = endpoint
    self.observedAt = observedAt
    self.success = success
    self.target = target
  }
}

/// A live metric signal. `value` is never absent; a JSON `null` decodes to `.null`.
public struct LiveSignal: Codable, Sendable, Equatable {
  public let availability: DataAvailability
  public let id: String
  public let label: String
  public let target: TargetRef
  public let unit: OpenEnum<MetricUnit>
  /// `boolean | number | string | null`.
  public let value: JSONScalar

  public init(availability: DataAvailability, id: String, label: String, target: TargetRef, unit: OpenEnum<MetricUnit>, value: JSONScalar) {
    self.availability = availability
    self.id = id
    self.label = label
    self.target = target
    self.unit = unit
    self.value = value
  }
}

/// Health of one overview source (`sources.alerts|checks|metrics`).
public struct SourceHealthCompat: Codable, Sendable, Equatable {
  public let error: String?
  public let lastSuccess: WireTimestamp?
  public let ok: Bool

  public init(error: String?, lastSuccess: WireTimestamp?, ok: Bool) {
    self.error = error
    self.lastSuccess = lastSuccess
    self.ok = ok
  }
}

/// The overview's source health.
public struct OverviewSources: Codable, Sendable, Equatable {
  public let alerts: SourceHealthCompat
  public let checks: SourceHealthCompat
  public let metrics: SourceHealthCompat

  public init(alerts: SourceHealthCompat, checks: SourceHealthCompat, metrics: SourceHealthCompat) {
    self.alerts = alerts
    self.checks = checks
    self.metrics = metrics
  }
}
