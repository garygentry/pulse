// Known enum sets for every enumerated wire field, with the contract fallback where it is a member.

/// `auth-mode`. Unknown: treat as no write access (display rule).
public enum AuthMode: String, CaseIterable, Sendable, Hashable { case none, proxyHeader = "proxy-header" }

/// `target-status`. Unknown: treat as `unknown`.
public enum TargetStatus: String, ContractFallback {
  case ok, warning, critical, unknown, suppressed
  public static let contractFallback = TargetStatus.unknown
}

/// `target-kind`. Unknown: generic target with no drill-down (display rule). Values outside the contract,
/// such as `"estate"`, decode as unknown.
public enum TargetKind: String, CaseIterable, Sendable, Hashable { case endpoint, host, service }

/// `overview-severity`. Unknown: display as the lowest severity, labelled unknown (display rule).
public enum OverviewSeverity: String, CaseIterable, Sendable, Hashable { case critical, warning, info }

/// `availability-state`. Unknown: treat as `unavailable`.
public enum AvailabilityState: String, ContractFallback {
  case current, stale, unavailable, notConfigured = "not-configured"
  public static let contractFallback = AvailabilityState.unavailable
}

/// `source-id`. Unknown: show under "other sources" (display rule).
public enum SourceID: String, CaseIterable, Sendable, Hashable {
  case alertmanagerAlerts = "alertmanager-alerts", alertmanagerReceivers = "alertmanager-receivers"
  case alertmanagerSilences = "alertmanager-silences", alertmanagerStatus = "alertmanager-status"
  case gatusStatuses = "gatus-statuses", grafanaHealth = "grafana-health", renderedEstate = "rendered-estate"
  case victoriametricsBuildinfo = "victoriametrics-buildinfo", victoriametricsSignals = "victoriametrics-signals"
  case victoriametricsTargets = "victoriametrics-targets", vmalertRules = "vmalert-rules"
}

/// `collection-class`. Unknown: show as a generic host (display rule).
public enum CollectionClass: String, CaseIterable, Sendable, Hashable {
  case excluded, hypervisorAPI = "hypervisor-api", managedLinux = "managed-linux", nasAPI = "nas-api"
  case probeOnly = "probe-only"
}

/// `unit`. Unknown: show the raw number with no unit (display rule).
public enum MetricUnit: String, CaseIterable, Sendable, Hashable {
  case state, percent, count, seconds, milliseconds, bytes, scalar
}

/// `alert-state`. Unknown: treat as `firing`.
public enum AlertState: String, ContractFallback {
  case firing, inhibited, silenced
  public static let contractFallback = AlertState.firing
}

/// `rule-health`. Unknown: treat as `unknown`.
public enum RuleHealth: String, ContractFallback {
  case healthy, unhealthy, unknown
  public static let contractFallback = RuleHealth.unknown
}

/// `silence-state`. Unknown: treat as `expired`.
public enum SilenceState: String, ContractFallback {
  case active, expired, pending
  public static let contractFallback = SilenceState.expired
}

/// `coverage-kind`. Unknown: generic covered target (display rule).
public enum CoverageKind: String, CaseIterable, Sendable, Hashable { case host, service }

/// `suppression-class`. Unknown: show as suppressed (display rule).
public enum SuppressionClass: String, CaseIterable, Sendable, Hashable {
  case excluded, expectedChurn = "expected-churn", knownExpected = "known-expected"
}

/// `declared-scrape-health`. Unknown: treat as `unknown`.
public enum DeclaredScrapeHealth: String, ContractFallback {
  case up, down, unknown
  public static let contractFallback = DeclaredScrapeHealth.unknown
}

/// `declared-scrape-state`. Unknown: treat as `unknown`.
public enum DeclaredScrapeState: String, ContractFallback {
  case engine, matched, missing, unexpected, unknown
  public static let contractFallback = DeclaredScrapeState.unknown
}

/// `credential-kind`. Unknown: show the display text only (display rule).
public enum CredentialKind: String, CaseIterable, Sendable, Hashable { case env, op }

/// `channel-kind`. Unknown: show the kind as text (display rule).
public enum ChannelKind: String, CaseIterable, Sendable, Hashable { case chat, email, push, telegram, webhook }

/// `deadman-kind`. Unknown: show as configured (display rule).
public enum DeadmanKind: String, CaseIterable, Sendable, Hashable { case plain, secretRef = "secret-ref" }

/// `command-output`. Unknown: show the name and command only (display rule).
public enum CommandOutput: String, CaseIterable, Sendable, Hashable { case exposition, scalar }

/// `delivery-form`. Unknown: show the value as text (display rule).
public enum DeliveryForm: String, CaseIterable, Sendable, Hashable { case compose, systemd }

/// `finding-severity`. Unknown: treat as `info`.
public enum FindingSeverity: String, ContractFallback {
  case error, warning, info
  public static let contractFallback = FindingSeverity.info
}

/// `finding-code`. Unknown: show the code as text (display rule). The 48 known codes are transcribed verbatim
/// from CONTRACT.md "Enum fallbacks" (`finding-code` row); case names are the camelCased raw values.
public enum FindingCode: String, CaseIterable, Sendable, Hashable {
  case backupCommandHost = "backup_command_host", connectLinkNoAddress = "connect_link_no_address"
  case connectLinkRefused = "connect_link_refused", duplicateCommandSignal = "duplicate_command_signal"
  case duplicateEstate = "duplicate_estate", duplicateIdentity = "duplicate_identity"
  case gatusUnsafeName = "gatus_unsafe_name", hostLocalProbeHost = "host_local_probe_host"
  case incompleteNasAPI = "incomplete_nas_api", inertAlertBinding = "inert_alert_binding"
  case invalidEnum = "invalid_enum", invalidHypervisorEndpoint = "invalid_hypervisor_endpoint"
  case invalidLayer = "invalid_layer", invalidTimezone = "invalid_timezone", malformedYAML = "malformed_yaml"
  case missingChatID = "missing_chat_id", missingField = "missing_field", missingRationale = "missing_rationale"
  case missingTimezone = "missing_timezone", missingVersion = "missing_version"
  case proposalAlreadyDecided = "proposal_already_decided", proposalCannotClearBase = "proposal_cannot_clear_base"
  case proposalDirtyTree = "proposal_dirty_tree", proposalInvalidEstate = "proposal_invalid_estate"
  case proposalNotFound = "proposal_not_found", proposalOverlayAmbiguous = "proposal_overlay_ambiguous"
  case proposalSignatureInvalid = "proposal_signature_invalid", proposalStale = "proposal_stale"
  case pushDeviceNotFound = "push_device_not_found", pushMisconfigured = "push_misconfigured"
  case pushNoDevices = "push_no_devices", pushNotConfigured = "push_not_configured"
  case pushOperatorRefused = "push_operator_refused", pushOperatorSecretMissing = "push_operator_secret_missing"
  case pushPairNoAddress = "push_pair_no_address", pushServerMissing = "push_server_missing"
  case pushServerUnreachable = "push_server_unreachable", pushTestFailed = "push_test_failed"
  case secretLiteral = "secret_literal", unknownField = "unknown_field", unresolvedChannel = "unresolved_channel"
  case unresolvedHost = "unresolved_host", unsupportedVersion = "unsupported_version"
  case webArtifactLeakDetected = "web_artifact_leak_detected"
  case webSensitiveChannelOptionOmitted = "web_sensitive_channel_option_omitted"
  case webUnsafeProvenance = "web_unsafe_provenance", webURLUserinfoRemoved = "web_url_userinfo_removed"
  case wrongType = "wrong_type"
}

/// `health-state`. Unknown: treat as `unknown`.
public enum HealthState: String, ContractFallback {
  case healthy, unhealthy, unknown, notConfigured = "not-configured"
  public static let contractFallback = HealthState.unknown
}

/// `range-id`. Unknown: hide the range (display rule).
public enum RangeID: String, CaseIterable, Sendable, Hashable { case h1 = "1h", h6 = "6h", h24 = "24h", d7 = "7d" }

/// `query-id`. Unknown: omit the chart (display rule). All fourteen ids.
public enum QueryID: String, CaseIterable, Sendable, Hashable {
  case alertsFiring = "alerts.firing", endpointCheckLatency = "endpoint.check.latency"
  case engineActiveSeries = "engine.active-series", engineDiskUsage = "engine.disk-usage"
  case engineIngestionRate = "engine.ingestion-rate", engineNotificationFailures = "engine.notification-failures"
  case engineNotificationLatency = "engine.notification-latency", estateLiveness = "estate.liveness"
  case hostCPUUtilization = "host.cpu.utilization", hostDiskUtilization = "host.disk.utilization"
  case hostLoad1m = "host.load.1m", hostMemoryUtilization = "host.memory.utilization"
  case serviceBackupAge = "service.backup-age", serviceDeepHealth = "service.deep-health"
}

/// Path parameter values accepted by `GET /api/history/estate/:queryId` (CONTRACT.md "Operations").
public enum EstateQueryID: String, CaseIterable, Sendable, Hashable {
  case estateLiveness = "estate.liveness", alertsFiring = "alerts.firing"
  case engineIngestionRate = "engine.ingestion-rate", engineActiveSeries = "engine.active-series"
  case engineDiskUsage = "engine.disk-usage", engineNotificationFailures = "engine.notification-failures"
  case engineNotificationLatency = "engine.notification-latency"
}

/// Path parameter values accepted by `GET /api/history/target/:drilldownId/:queryId`.
public enum TargetQueryID: String, CaseIterable, Sendable, Hashable {
  case estateLiveness = "estate.liveness", hostCPUUtilization = "host.cpu.utilization"
  case hostMemoryUtilization = "host.memory.utilization", hostDiskUtilization = "host.disk.utilization"
  case hostLoad1m = "host.load.1m", serviceDeepHealth = "service.deep-health"
  case serviceBackupAge = "service.backup-age", endpointCheckLatency = "endpoint.check.latency"
}

/// `attribution`. Unknown: treat as `unmatched`.
public enum Attribution: String, ContractFallback {
  case matched, unmatched
  public static let contractFallback = Attribution.unmatched
}

/// `interval-state`. Unknown: treat as `failed`.
public enum IntervalState: String, ContractFallback {
  case firing, failed
  public static let contractFallback = IntervalState.failed
}

/// `provenance`. Unknown: show the value as text (display rule).
public enum IntervalProvenance: String, CaseIterable, Sendable, Hashable { case gatus, vmalert }

/// `history-severity`. Unknown: treat as `unknown`.
public enum HistorySeverity: String, ContractFallback {
  case critical, warning, info, unknown
  public static let contractFallback = HistorySeverity.unknown
}

/// `bundle-error-kind`. Unknown: show "estate bundle failed to load" (display rule).
public enum BundleErrorKind: String, CaseIterable, Sendable, Hashable {
  case missing, unreadable, unparseable, version, structure, incoherent
}

/// `api-error-code`. Unknown: treat as a generic failure and show the message (display rule).
/// The 28 known codes, transcribed from CONTRACT.md `ErrorEnvelope.code`.
public enum APIErrorCode: String, CaseIterable, Sendable, Hashable {
  case apiNotFound = "API_NOT_FOUND", cycleBuildFailed = "CYCLE_BUILD_FAILED"
  case deviceCapReached = "DEVICE_CAP_REACHED"
  case estateBundleIncoherent = "ESTATE_BUNDLE_INCOHERENT", estateBundleMissing = "ESTATE_BUNDLE_MISSING"
  case estateBundleStructure = "ESTATE_BUNDLE_STRUCTURE", estateBundleUnparseable = "ESTATE_BUNDLE_UNPARSEABLE"
  case estateBundleUnreadable = "ESTATE_BUNDLE_UNREADABLE", estateBundleVersion = "ESTATE_BUNDLE_VERSION"
  case historyCancelled = "HISTORY_CANCELLED", historyLimitExceeded = "HISTORY_LIMIT_EXCEEDED"
  case historyOverloaded = "HISTORY_OVERLOADED", internalError = "INTERNAL_ERROR"
  case invalidRequest = "INVALID_REQUEST", methodNotAllowed = "METHOD_NOT_ALLOWED"
  case modelChanged = "MODEL_CHANGED", notReady = "NOT_READY", pairingRefused = "PAIRING_REFUSED"
  case payloadTooLarge = "PAYLOAD_TOO_LARGE", pushUnavailable = "PUSH_UNAVAILABLE"
  case queryNotApplicable = "QUERY_NOT_APPLICABLE", queryNotFound = "QUERY_NOT_FOUND"
  case rangeUnsupported = "RANGE_UNSUPPORTED", rateLimited = "RATE_LIMITED"
  case sourceTimeout = "SOURCE_TIMEOUT", sourceUnavailable = "SOURCE_UNAVAILABLE"
  case targetNotFound = "TARGET_NOT_FOUND", unauthorized = "UNAUTHORIZED"
}

/// `api-error-code` prefix that marks a `BundleErrorBody` rather than an `ErrorEnvelope`.
public let bundleErrorCodePrefix = "ESTATE_BUNDLE_"
