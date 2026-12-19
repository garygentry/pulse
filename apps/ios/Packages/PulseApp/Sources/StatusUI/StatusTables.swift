import Foundation
import PulseKit

/// The normalised alert-severity keys of the web's `ALERT_SEVERITY` map.
public enum AlertSeverityKey: String, CaseIterable, Sendable, Hashable {
  case critical, warning, info, unknown
}

/// The keys of the web's `ALERT_STATE` map.
public enum AlertStateKey: String, CaseIterable, Sendable, Hashable {
  case critical, warning, info, unknown, suppressed

  /// A firing alert takes its severity's key.
  public init(firing severity: AlertSeverityKey) {
    switch severity {
    case .critical: self = .critical
    case .warning: self = .warning
    case .info: self = .info
    case .unknown: self = .unknown
    }
  }
}

/// Host coverage (the web's `HostCoverage`). Produced by MonitoringCore's inventory model and converted by raw
/// value.
public enum HostCoverageKey: String, CaseIterable, Sendable, Hashable {
  case covered, gap, suppressed, unknown
}

/// A history interval's presentation key (web `AlertIntervalStatus`): a firing interval takes its lane's
/// severity, a `failed` interval is its own state.
public enum AlertIntervalKey: String, CaseIterable, Sendable, Hashable {
  case critical, warning, info, unknown, failed
}

/// The one status-to-tone mapping every screen and notification uses.
///
/// Each table is a Swift literal equal to the web map of the same name. `StatusTableParityTests` pins them to
/// `web-status-tables.json`, which `tests/ios/status-tables.test.ts` pins to the web source. Each function applies the
/// contract fallback first, then the web normaliser, then the table. Nothing here throws, and every input yields a
/// presentation.
public enum StatusTables {
  /// Target status (`TARGET_STATUS`). An unknown wire value resolves to `.unknown`, the `target-status` contract
  /// fallback, so it shows neutral, labelled "Unknown".
  public static func targetStatus(_ raw: OpenEnum<TargetStatus>) -> StatusPresentation {
    entry(raw.resolved).presentation
  }

  /// `alertSeverityOf`: exactly `"critical"`, `"warning"` or `"info"` (case-sensitive, like the web's `===`);
  /// anything else, including `""`, is `.unknown`.
  /// Use it for `ActiveAlert.severity` (a free string) and for `OverviewAlertSummary.severity.rawValue`.
  public static func alertSeverityKey(_ raw: String) -> AlertSeverityKey {
    switch raw {
    case "critical": .critical
    case "warning": .warning
    case "info": .info
    default: .unknown
    }
  }

  /// Alert severity (`ALERT_SEVERITY`) after `alertSeverityKey(_:)`. Outside the known set: neutral, "Unknown".
  public static func alertSeverity(_ raw: String) -> StatusPresentation {
    entry(alertSeverityKey(raw)).presentation
  }

  /// `alertStateOf` after the contract fallback. An unknown state is first treated as `firing` (the `alert-state`
  /// contract fallback). A firing alert takes its normalised severity, and `inhibited` and `silenced` become
  /// `.suppressed`. This differs from the web only for unknown states.
  public static func alertStateKey(state: OpenEnum<AlertState>, severity: String) -> AlertStateKey {
    switch state.resolved {
    case .firing: AlertStateKey(firing: alertSeverityKey(severity))
    case .inhibited, .silenced: .suppressed
    }
  }

  /// Alert state (`ALERT_STATE`) for an alert's delivery state and free-form severity.
  public static func alertState(state: OpenEnum<AlertState>, severity: String) -> StatusPresentation {
    entry(alertStateKey(state: state, severity: severity)).presentation
  }

  // MARK: Tables (internal; read by StatusTableParityTests through @testable import)

  static func entry(_ status: TargetStatus) -> StatusTableEntry {
    switch status {
    case .ok: StatusTableEntry(tone: .ok, label: StatusUIStrings.targetOK, icon: .circleCheck)
    case .warning: StatusTableEntry(tone: .warn, label: StatusUIStrings.targetWarning, icon: .triangleAlert)
    case .critical: StatusTableEntry(tone: .danger, label: StatusUIStrings.targetCritical, icon: .octagonAlert)
    case .unknown: StatusTableEntry(tone: .neutral, label: StatusUIStrings.targetUnknown, icon: .circleHelp)
    case .suppressed:
      StatusTableEntry(tone: .neutral, label: StatusUIStrings.targetSuppressed, icon: .circleMinus, variant: .outline)
    }
  }

  static func entry(_ key: AlertSeverityKey) -> StatusTableEntry {
    switch key {
    case .critical: StatusTableEntry(tone: .danger, label: StatusUIStrings.severityCritical, icon: .octagonAlert)
    case .warning: StatusTableEntry(tone: .warn, label: StatusUIStrings.severityWarning, icon: .triangleAlert)
    case .info: StatusTableEntry(tone: .info, label: StatusUIStrings.severityInfo, icon: .info)
    case .unknown: StatusTableEntry(tone: .neutral, label: StatusUIStrings.severityUnknown, icon: .circleHelp)
    }
  }

  /// `ALERT_STATE` is `{...ALERT_SEVERITY, suppressed}` on the web.
  static func entry(_ key: AlertStateKey) -> StatusTableEntry {
    switch key {
    case .critical: entry(AlertSeverityKey.critical)
    case .warning: entry(AlertSeverityKey.warning)
    case .info: entry(AlertSeverityKey.info)
    case .unknown: entry(AlertSeverityKey.unknown)
    case .suppressed:
      StatusTableEntry(tone: .neutral, label: StatusUIStrings.alertSuppressed, icon: .bell, variant: .outline)
    }
  }
}

extension StatusTables {
  // MARK: Indirections (web `status/target-status.ts`). Each returns a `TargetStatus`; present it with
  // `targetStatus(.known(_))`, so there is still one tone mapping.

  /// `HEALTH_STATUS`: healthy → ok, unhealthy → critical, unknown and not-configured → unknown. An unknown wire
  /// value resolves to `.unknown` (the `health-state` fallback) first.
  public static func health(_ raw: OpenEnum<HealthState>) -> TargetStatus {
    switch raw.resolved {
    case .healthy: .ok
    case .unhealthy: .critical
    case .unknown, .notConfigured: .unknown
    }
  }

  /// `RULE_HEALTH_STATUS`: healthy → ok, unhealthy → critical, unknown → unknown.
  public static func ruleHealth(_ raw: OpenEnum<RuleHealth>) -> TargetStatus {
    switch raw.resolved {
    case .healthy: .ok
    case .unhealthy: .critical
    case .unknown: .unknown
    }
  }

  /// `COVERAGE_STATUS`: covered → ok, gap → warning, suppressed → suppressed, unknown → unknown. Compose with the
  /// estate staleness rule before presenting.
  public static func coverage(_ key: HostCoverageKey) -> TargetStatus {
    switch key {
    case .covered: .ok
    case .gap: .warning
    case .suppressed: .suppressed
    case .unknown: .unknown
    }
  }

  /// `DIFF_STATUS`: matched and engine → ok, missing and unexpected → warning, unknown → unknown. An unknown wire
  /// value resolves to `.unknown` (the `declared-scrape-state` fallback) first.
  public static func declaredScrape(_ raw: OpenEnum<DeclaredScrapeState>) -> TargetStatus {
    switch raw.resolved {
    case .matched, .engine: .ok
    case .missing, .unexpected: .warning
    case .unknown: .unknown
    }
  }

  /// `SCRAPE_HEALTH_STATUS`: up → ok, down → critical, unknown → unknown.
  public static func scrapeHealth(_ raw: OpenEnum<DeclaredScrapeHealth>) -> TargetStatus {
    switch raw.resolved {
    case .up: .ok
    case .down: .critical
    case .unknown: .unknown
    }
  }

  /// `FINDING_SEVERITY_STATUS`: error → critical, warning → warning, info → unknown. An unknown wire value resolves
  /// to `info` (the `finding-severity` fallback), so it is unknown.
  public static func findingSeverity(_ raw: OpenEnum<FindingSeverity>) -> TargetStatus {
    switch raw.resolved {
    case .error: .critical
    case .warning: .warning
    case .info: .unknown
    }
  }

  /// `SWIM_ROW_STATUS` for a row with something firing in the window: critical → critical, warning → warning,
  /// info and unknown → unknown. A row with nothing firing is `.ok`; the caller applies that rule.
  public static func swimRow(_ key: AlertSeverityKey) -> TargetStatus {
    switch key {
    case .critical: .critical
    case .warning: .warning
    case .info, .unknown: .unknown
    }
  }

  // MARK: Pinned presentation map

  /// `ALERT_INTERVAL` after `alertIntervalStatusOf`: `.firing` takes the lane severity's entry; `.failed`, and an
  /// unknown state (the `interval-state` fallback is `failed`), is neutral outline "Failed".
  public static func interval(state: OpenEnum<IntervalState>, severity: AlertSeverityKey) -> StatusPresentation {
    entry(intervalKey(state: state, severity: severity)).presentation
  }

  /// The `ALERT_INTERVAL` key for `interval(state:severity:)`.
  public static func intervalKey(state: OpenEnum<IntervalState>, severity: AlertSeverityKey) -> AlertIntervalKey {
    switch state.resolved {
    case .failed: .failed
    case .firing:
      switch severity {
      case .critical: .critical
      case .warning: .warning
      case .info: .info
      case .unknown: .unknown
      }
    }
  }

  // MARK: App-only tables (no web status map)

  /// Part markers. An unknown wire state resolves to `.unavailable` (the `availability-state` fallback).
  public static func availability(_ state: OpenEnum<AvailabilityState>) -> StatusPresentation {
    entry(state.resolved).presentation
  }

  /// A check result: `true` → ok, `false` → critical, `nil` (no result yet) → unknown. Never `.ok` for `nil`.
  public static func checkResult(_ success: Bool?) -> TargetStatus {
    switch success {
    case true?: .ok
    case false?: .critical
    case nil: .unknown
    }
  }

  /// Silence state. The web shows it as text only, so the tones are app-only. An unknown wire state resolves to
  /// `.expired` (the `silence-state` fallback).
  public static func silence(_ state: OpenEnum<SilenceState>) -> StatusPresentation {
    entry(state.resolved).presentation
  }

  // MARK: Tables (internal; read by StatusTableParityTests through @testable import)

  /// `ALERT_INTERVAL` is `{...ALERT_SEVERITY, failed}` on the web.
  static func entry(_ key: AlertIntervalKey) -> StatusTableEntry {
    switch key {
    case .critical: entry(AlertSeverityKey.critical)
    case .warning: entry(AlertSeverityKey.warning)
    case .info: entry(AlertSeverityKey.info)
    case .unknown: entry(AlertSeverityKey.unknown)
    case .failed:
      StatusTableEntry(tone: .neutral, label: StatusUIStrings.intervalFailed, icon: .circleX, variant: .outline)
    }
  }

  static func entry(_ state: AvailabilityState) -> StatusTableEntry {
    switch state {
    case .current: StatusTableEntry(tone: .ok, label: StatusUIStrings.availabilityCurrent, icon: .circleCheck)
    case .stale: StatusTableEntry(tone: .warn, label: StatusUIStrings.availabilityStale, icon: .clock)
    case .unavailable: StatusTableEntry(tone: .danger, label: StatusUIStrings.availabilityUnavailable, icon: .circleX)
    case .notConfigured:
      StatusTableEntry(tone: .neutral, label: StatusUIStrings.availabilityNotConfigured, icon: .circleMinus,
                       variant: .outline)
    }
  }

  static func entry(_ state: SilenceState) -> StatusTableEntry {
    switch state {
    case .active: StatusTableEntry(tone: .info, label: StatusUIStrings.silenceActive, icon: .bell)
    case .pending: StatusTableEntry(tone: .pending, label: StatusUIStrings.silencePending, icon: .clock)
    case .expired:
      StatusTableEntry(tone: .neutral, label: StatusUIStrings.silenceExpired, icon: .circleMinus, variant: .outline)
    }
  }
}

/// One table row: the web entry's four pinned fields, with the icon kept as its Lucide token so the parity test
/// compares tokens and the map is applied in one place.
struct StatusTableEntry: Sendable, Hashable {
  let tone: Tone
  let label: LocalizedStringResource
  let icon: LucideIcon
  var variant: StatusVariant = .soft

  var presentation: StatusPresentation {
    StatusPresentation(tone: tone, label: label, symbol: icon.sfSymbol, variant: variant)
  }

  static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.tone == rhs.tone && lhs.label == rhs.label && lhs.icon == rhs.icon && lhs.variant == rhs.variant
  }

  func hash(into hasher: inout Hasher) {
    hasher.combine(tone)
    hasher.combine(label.key)
    hasher.combine(icon)
    hasher.combine(variant)
  }
}
