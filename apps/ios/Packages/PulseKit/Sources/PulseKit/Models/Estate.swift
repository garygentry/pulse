// `GET /api/estate`, including the full estate model.

/// `GET /api/estate`. `estate` is the full estate model.
public struct EstatePayload: Codable, Sendable, Equatable {
  public let coverage: AvailabilitySection<CoverageReport>
  public let declaredVersusScraped: AvailabilitySection<[DeclaredScrapeComparison]>
  public let estate: WebEstateModel
  public let findings: AvailabilitySection<FindingsReport>
  public let generatedAt: WireTimestamp
  public let liveTargets: [EstateTargetState]

  public init(coverage: AvailabilitySection<CoverageReport>, declaredVersusScraped: AvailabilitySection<[DeclaredScrapeComparison]>, estate: WebEstateModel, findings: AvailabilitySection<FindingsReport>, generatedAt: WireTimestamp, liveTargets: [EstateTargetState]) {
    self.coverage = coverage
    self.declaredVersusScraped = declaredVersusScraped
    self.estate = estate
    self.findings = findings
    self.generatedAt = generatedAt
    self.liveTargets = liveTargets
  }
}

/// `coverage.value`.
public struct CoverageReport: Codable, Sendable, Equatable {
  /// A `sha256:` hash id. Not validated client-side.
  public let bundleId: String
  public let covered: [CoverageEntry]
  /// Constant 2; decoded without a value check.
  public let formatVersion: Int
  public let gaps: [CoverageEntry]
  public let suppressed: [CoverageEntry]

  public init(bundleId: String, covered: [CoverageEntry], formatVersion: Int, gaps: [CoverageEntry], suppressed: [CoverageEntry]) {
    self.bundleId = bundleId
    self.covered = covered
    self.formatVersion = formatVersion
    self.gaps = gaps
    self.suppressed = suppressed
  }
}

/// One coverage entry.
public struct CoverageEntry: Codable, Sendable, Equatable {
  public let artifacts: [String]
  public let collectionClass: OpenEnum<CollectionClass>
  public let kind: OpenEnum<CoverageKind>
  public let name: String
  public let suppressed: EstateSuppression?

  public init(artifacts: [String], collectionClass: OpenEnum<CollectionClass>, kind: OpenEnum<CoverageKind>, name: String, suppressed: EstateSuppression?) {
    self.artifacts = artifacts
    self.collectionClass = collectionClass
    self.kind = kind
    self.name = name
    self.suppressed = suppressed
  }
}

/// A declared target compared with what is scraped.
public struct DeclaredScrapeComparison: Codable, Sendable, Equatable {
  public let drilldownId: String
  public let health: OpenEnum<DeclaredScrapeHealth>?
  public let job: String?
  public let message: String
  public let scrapeTarget: String?
  public let state: OpenEnum<DeclaredScrapeState>

  public init(drilldownId: String, health: OpenEnum<DeclaredScrapeHealth>?, job: String?, message: String, scrapeTarget: String?, state: OpenEnum<DeclaredScrapeState>) {
    self.drilldownId = drilldownId
    self.health = health
    self.job = job
    self.message = message
    self.scrapeTarget = scrapeTarget
    self.state = state
  }
}

/// `findings.value`.
public struct FindingsReport: Codable, Sendable, Equatable {
  public let bundleId: String
  public let findings: [Finding]
  public let formatVersion: Int

  public init(bundleId: String, findings: [Finding], formatVersion: Int) {
    self.bundleId = bundleId
    self.findings = findings
    self.formatVersion = formatVersion
  }
}

/// One estate finding.
public struct Finding: Codable, Sendable, Equatable {
  public let code: OpenEnum<FindingCode>
  public let file: String
  public let fix: String
  public let message: String
  public let path: String
  public let severity: OpenEnum<FindingSeverity>

  public init(code: OpenEnum<FindingCode>, file: String, fix: String, message: String, path: String, severity: OpenEnum<FindingSeverity>) {
    self.code = code
    self.file = file
    self.fix = fix
    self.message = message
    self.path = path
    self.severity = severity
  }
}

/// A live target (`liveTargets[]`).
public struct EstateTargetState: Codable, Sendable, Equatable {
  public let alertFingerprints: [String]
  public let availability: DataAvailability
  public let name: String
  public let state: OpenEnum<HealthState>
  public let target: TargetRef

  public init(alertFingerprints: [String], availability: DataAvailability, name: String, state: OpenEnum<HealthState>, target: TargetRef) {
    self.alertFingerprints = alertFingerprints
    self.availability = availability
    self.name = name
    self.state = state
    self.target = target
  }
}

/// The estate model.
public struct WebEstateModel: Codable, Sendable, Equatable {
  public let bundleId: String
  public let channels: [EstateChannel]
  public let estate: EstateHeader
  public let formatVersion: Int
  public let hosts: [EstateHost]
  public let routingOverrides: [RoutingOverride]
  public let services: [EstateService]
  public let suppressions: [EstateSuppressionRule]

  public init(bundleId: String, channels: [EstateChannel], estate: EstateHeader, formatVersion: Int, hosts: [EstateHost], routingOverrides: [RoutingOverride], services: [EstateService], suppressions: [EstateSuppressionRule]) {
    self.bundleId = bundleId
    self.channels = channels
    self.estate = estate
    self.formatVersion = formatVersion
    self.hosts = hosts
    self.routingOverrides = routingOverrides
    self.services = services
    self.suppressions = suppressions
  }
}

/// A notification channel.
public struct EstateChannel: Codable, Sendable, Equatable {
  public let credential: CredentialRef
  public let kind: OpenEnum<ChannelKind>
  public let name: String
  public let options: [String: JSONScalar]?
  public let provenance: Provenance

  public init(credential: CredentialRef, kind: OpenEnum<ChannelKind>, name: String, options: [String: JSONScalar]?, provenance: Provenance) {
    self.credential = credential
    self.kind = kind
    self.name = name
    self.options = options
    self.provenance = provenance
  }
}

/// The estate header.
public struct EstateHeader: Codable, Sendable, Equatable {
  public let deadman: Deadman
  public let dnsResolver: String?
  public let domains: [String]
  public let name: String
  public let retention: String?
  public let schemaMajor: Int
  public let timezone: String

  public init(deadman: Deadman, dnsResolver: String?, domains: [String], name: String, retention: String?, schemaMajor: Int, timezone: String) {
    self.deadman = deadman
    self.dnsResolver = dnsResolver
    self.domains = domains
    self.name = name
    self.retention = retention
    self.schemaMajor = schemaMajor
    self.timezone = timezone
  }
}

/// The dead-man switch configuration.
public struct Deadman: Codable, Sendable, Equatable {
  public let configured: Bool
  public let kind: OpenEnum<DeadmanKind>

  public init(configured: Bool, kind: OpenEnum<DeadmanKind>) {
    self.configured = configured
    self.kind = kind
  }
}

/// `estate.hosts[]`. `detail` depends on `collectionClass`.
public struct EstateHost: Codable, Sendable, Equatable {
  public let addresses: [String]
  public let artifacts: [String]
  public let collectionClass: OpenEnum<CollectionClass>
  /// Decoded after `collectionClass`, from the same container.
  public let detail: EstateHostDetail
  public let drilldownId: String
  public let expectedChurn: Bool
  public let name: String
  public let provenance: Provenance
  public let scrapeIntervalClass: String?
  public let scrapeTargets: [ScrapeTarget]
  public let suppressed: EstateSuppression?

  public init(
    addresses: [String], artifacts: [String], collectionClass: OpenEnum<CollectionClass>, detail: EstateHostDetail,
    drilldownId: String, expectedChurn: Bool, name: String, provenance: Provenance, scrapeIntervalClass: String?,
    scrapeTargets: [ScrapeTarget], suppressed: EstateSuppression?
  ) {
    self.addresses = addresses
    self.artifacts = artifacts
    self.collectionClass = collectionClass
    self.detail = detail
    self.drilldownId = drilldownId
    self.expectedChurn = expectedChurn
    self.name = name
    self.provenance = provenance
    self.scrapeIntervalClass = scrapeIntervalClass
    self.scrapeTargets = scrapeTargets
    self.suppressed = suppressed
  }

  private enum CodingKeys: String, CodingKey {
    case addresses, artifacts, collectionClass, detail, drilldownId, expectedChurn, name, provenance
    case scrapeIntervalClass, scrapeTargets, suppressed
  }

  private struct APIDetail: Codable {
    let apiEndpoint: String?
    let credential: CredentialRef?
  }

  private struct ProbeContainer: Codable {
    let probe: ProbeDetail
  }

  private struct Empty: Codable {}

  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    addresses = try c.decode([String].self, forKey: .addresses)
    artifacts = try c.decode([String].self, forKey: .artifacts)
    collectionClass = try c.decode(OpenEnum<CollectionClass>.self, forKey: .collectionClass)
    switch collectionClass {
    case .known(.excluded):
      _ = try c.decode(Empty.self, forKey: .detail)
      detail = .excluded
    case .known(.hypervisorAPI):
      let api = try c.decode(APIDetail.self, forKey: .detail)
      guard let endpoint = api.apiEndpoint, let credential = api.credential else {
        throw DecodingError.dataCorruptedError(
          forKey: .detail, in: c, debugDescription: "hypervisor-api detail needs apiEndpoint and credential")
      }
      detail = .hypervisorAPI(apiEndpoint: endpoint, credential: credential)
    case .known(.managedLinux):
      detail = .managedLinux(try c.decode(ManagedLinuxDetail.self, forKey: .detail))
    case .known(.nasAPI):
      let api = try c.decode(APIDetail.self, forKey: .detail)
      detail = .nasAPI(apiEndpoint: api.apiEndpoint, credential: api.credential)
    case .known(.probeOnly):
      detail = .probeOnly(probe: try c.decode(ProbeContainer.self, forKey: .detail).probe)
    case .unknown:
      detail = .unknown
    }
    drilldownId = try c.decode(String.self, forKey: .drilldownId)
    expectedChurn = try c.decode(Bool.self, forKey: .expectedChurn)
    name = try c.decode(String.self, forKey: .name)
    provenance = try c.decode(Provenance.self, forKey: .provenance)
    scrapeIntervalClass = try c.decodeIfPresent(String.self, forKey: .scrapeIntervalClass)
    scrapeTargets = try c.decode([ScrapeTarget].self, forKey: .scrapeTargets)
    suppressed = try c.decodeIfPresent(EstateSuppression.self, forKey: .suppressed)
  }

  public func encode(to encoder: any Encoder) throws {
    var c = encoder.container(keyedBy: CodingKeys.self)
    try c.encode(addresses, forKey: .addresses)
    try c.encode(artifacts, forKey: .artifacts)
    try c.encode(collectionClass, forKey: .collectionClass)
    switch detail {
    case .excluded:
      try c.encode(Empty(), forKey: .detail)
    case .hypervisorAPI(let endpoint, let credential):
      try c.encode(APIDetail(apiEndpoint: endpoint, credential: credential), forKey: .detail)
    case .managedLinux(let managed):
      try c.encode(managed, forKey: .detail)
    case .nasAPI(let endpoint, let credential):
      var nested = c.nestedContainer(keyedBy: APIDetailKeys.self, forKey: .detail)
      try nested.encode(endpoint, forKey: .apiEndpoint)
      try nested.encode(credential, forKey: .credential)
    case .probeOnly(let probe):
      try c.encode(ProbeContainer(probe: probe), forKey: .detail)
    case .unknown:
      break
    }
    try c.encode(drilldownId, forKey: .drilldownId)
    try c.encode(expectedChurn, forKey: .expectedChurn)
    try c.encode(name, forKey: .name)
    try c.encode(provenance, forKey: .provenance)
    try c.encodeIfPresent(scrapeIntervalClass, forKey: .scrapeIntervalClass)
    try c.encode(scrapeTargets, forKey: .scrapeTargets)
    try c.encodeIfPresent(suppressed, forKey: .suppressed)
  }

  private enum APIDetailKeys: String, CodingKey { case apiEndpoint, credential }
}

/// The per-class `detail` object. An unknown class keeps no detail.
public enum EstateHostDetail: Sendable, Equatable {
  case excluded
  case hypervisorAPI(apiEndpoint: String, credential: CredentialRef)
  case managedLinux(ManagedLinuxDetail)
  case nasAPI(apiEndpoint: String?, credential: CredentialRef?)
  case probeOnly(probe: ProbeDetail)
  /// `collectionClass` was unknown; `detail` is skipped without decoding.
  case unknown
}

/// Detail for a `managed-linux` host.
public struct ManagedLinuxDetail: Codable, Sendable, Equatable {
  public let cadvisor: Bool
  public let commandSignals: [CommandSignal]
  public let deliveryForm: OpenEnum<DeliveryForm>
  public let exporterPorts: [Int]
  public let heartbeat: Bool

  public init(cadvisor: Bool, commandSignals: [CommandSignal], deliveryForm: OpenEnum<DeliveryForm>, exporterPorts: [Int], heartbeat: Bool) {
    self.cadvisor = cadvisor
    self.commandSignals = commandSignals
    self.deliveryForm = deliveryForm
    self.exporterPorts = exporterPorts
    self.heartbeat = heartbeat
  }
}

/// A command signal. `labels`, `metric` and `upMetric` exist only when `output == scalar`.
public struct CommandSignal: Codable, Sendable, Equatable {
  public let command: String
  public let credential: CredentialRef?
  public let interval: String
  public let name: String
  public let output: OpenEnum<CommandOutput>
  public let labels: [String: String]?
  public let metric: String?
  public let upMetric: String?

  public init(command: String, credential: CredentialRef?, interval: String, name: String, output: OpenEnum<CommandOutput>, labels: [String: String]?, metric: String?, upMetric: String?) {
    self.command = command
    self.credential = credential
    self.interval = interval
    self.name = name
    self.output = output
    self.labels = labels
    self.metric = metric
    self.upMetric = upMetric
  }
}

/// A probe-only host's probe.
public struct ProbeDetail: Codable, Sendable, Equatable {
  public let expect: String?
  public let kind: String
  public let target: String

  public init(expect: String?, kind: String, target: String) {
    self.expect = expect
    self.kind = kind
    self.target = target
  }
}

/// A scrape target.
public struct ScrapeTarget: Codable, Sendable, Equatable {
  public let instance: String
  public let job: String

  public init(instance: String, job: String) {
    self.instance = instance
    self.job = job
  }
}

/// A severity routing override.
public struct RoutingOverride: Codable, Sendable, Equatable {
  public let channels: [String]
  public let provenance: Provenance
  public let severity: String

  public init(channels: [String], provenance: Provenance, severity: String) {
    self.channels = channels
    self.provenance = provenance
    self.severity = severity
  }
}

/// A declared service.
public struct EstateService: Codable, Sendable, Equatable {
  public let alerts: [ServiceAlertBinding]
  public let artifacts: [String]
  public let backupFreshness: BackupFreshness?
  public let deepHealth: Bool
  public let deepHealthDetail: DeepHealthDetail?
  public let drilldownId: String
  public let gatusEndpoints: [String]
  public let host: String
  public let ingressUrl: String?
  public let kind: String
  public let managed: Bool
  public let name: String
  public let provenance: Provenance
  public let suppressed: EstateSuppression?

  public init(alerts: [ServiceAlertBinding], artifacts: [String], backupFreshness: BackupFreshness?, deepHealth: Bool, deepHealthDetail: DeepHealthDetail?, drilldownId: String, gatusEndpoints: [String], host: String, ingressUrl: String?, kind: String, managed: Bool, name: String, provenance: Provenance, suppressed: EstateSuppression?) {
    self.alerts = alerts
    self.artifacts = artifacts
    self.backupFreshness = backupFreshness
    self.deepHealth = deepHealth
    self.deepHealthDetail = deepHealthDetail
    self.drilldownId = drilldownId
    self.gatusEndpoints = gatusEndpoints
    self.host = host
    self.ingressUrl = ingressUrl
    self.kind = kind
    self.managed = managed
    self.name = name
    self.provenance = provenance
    self.suppressed = suppressed
  }
}

/// An alert binding on a service check.
public struct ServiceAlertBinding: Codable, Sendable, Equatable {
  public let description: String?
  public let enabled: Bool?
  public let failureThreshold: Int?
  public let sendOnResolved: Bool?
  public let successThreshold: Int?
  public let type: String

  public init(description: String?, enabled: Bool?, failureThreshold: Int?, sendOnResolved: Bool?, successThreshold: Int?, type: String) {
    self.description = description
    self.enabled = enabled
    self.failureThreshold = failureThreshold
    self.sendOnResolved = sendOnResolved
    self.successThreshold = successThreshold
    self.type = type
  }
}

/// Backup-freshness configuration.
public struct BackupFreshness: Codable, Sendable, Equatable {
  public let hasCommand: Bool
  public let interval: String
  public let signal: String
  public let threshold: String

  public init(hasCommand: Bool, interval: String, signal: String, threshold: String) {
    self.hasCommand = hasCommand
    self.interval = interval
    self.signal = signal
    self.threshold = threshold
  }
}

/// Deep-health configuration.
public struct DeepHealthDetail: Codable, Sendable, Equatable {
  public let alertExpression: String
  public let credential: CredentialRef?
  public let endpoint: String
  public let hostLocal: Bool
  public let metrics: [String]
  public let responseMapping: [String: String]

  public init(alertExpression: String, credential: CredentialRef?, endpoint: String, hostLocal: Bool, metrics: [String], responseMapping: [String: String]) {
    self.alertExpression = alertExpression
    self.credential = credential
    self.endpoint = endpoint
    self.hostLocal = hostLocal
    self.metrics = metrics
    self.responseMapping = responseMapping
  }
}

/// A suppression rule.
public struct EstateSuppressionRule: Codable, Sendable, Equatable {
  public let `class`: OpenEnum<SuppressionClass>
  public let provenance: Provenance
  public let rationale: String
  public let resolves: [String]
  public let target: String

  public init(`class`: OpenEnum<SuppressionClass>, provenance: Provenance, rationale: String, resolves: [String], target: String) {
    self.`class` = `class`
    self.provenance = provenance
    self.rationale = rationale
    self.resolves = resolves
    self.target = target
  }
}
