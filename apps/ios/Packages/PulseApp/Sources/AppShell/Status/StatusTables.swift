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
    case .ok: StatusTableEntry(tone: .ok, label: ShellStrings.targetOK, icon: .circleCheck)
    case .warning: StatusTableEntry(tone: .warn, label: ShellStrings.targetWarning, icon: .triangleAlert)
    case .critical: StatusTableEntry(tone: .danger, label: ShellStrings.targetCritical, icon: .octagonAlert)
    case .unknown: StatusTableEntry(tone: .neutral, label: ShellStrings.targetUnknown, icon: .circleHelp)
    case .suppressed:
      StatusTableEntry(tone: .neutral, label: ShellStrings.targetSuppressed, icon: .circleMinus, variant: .outline)
    }
  }

  static func entry(_ key: AlertSeverityKey) -> StatusTableEntry {
    switch key {
    case .critical: StatusTableEntry(tone: .danger, label: ShellStrings.severityCritical, icon: .octagonAlert)
    case .warning: StatusTableEntry(tone: .warn, label: ShellStrings.severityWarning, icon: .triangleAlert)
    case .info: StatusTableEntry(tone: .info, label: ShellStrings.severityInfo, icon: .info)
    case .unknown: StatusTableEntry(tone: .neutral, label: ShellStrings.severityUnknown, icon: .circleHelp)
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
      StatusTableEntry(tone: .neutral, label: ShellStrings.alertSuppressed, icon: .bell, variant: .outline)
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
