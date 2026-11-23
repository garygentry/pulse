import Foundation
import MonitoringCore
import PulseKit

/// Monitoring's resource bundle and display strings. Each member is a literal-key initialiser call so string
/// extraction fills `Localizable.xcstrings`.
enum MonitoringStrings {
  static var bundle: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }

  /// Polite announcement: the firing count went up by `count`.
  static func firingNew(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("a11y.firing.new %lld", defaultValue: "\(count) new firing alerts", bundle: bundle,
                            comment: "VoiceOver announcement: the number of firing alerts rose by the count.")
  }
  /// Polite announcement: the firing count went down by `count`.
  static func firingFewer(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("a11y.firing.fewer %lld", defaultValue: "\(count) fewer firing alerts", bundle: bundle,
                            comment: "VoiceOver announcement: the number of firing alerts fell by the count.")
  }
  /// Polite announcement: the worst status shown changed; `status` is a status label.
  static func worstStatus(_ status: String) -> LocalizedStringResource {
    LocalizedStringResource("a11y.worst.status %@", defaultValue: "Worst status now \(status)", bundle: bundle,
                            comment: "VoiceOver announcement. The argument is a target status label, such as Critical.")
  }
  /// Polite announcement: the worst firing severity changed; `severity` is a severity label.
  static func worstSeverity(_ severity: String) -> LocalizedStringResource {
    LocalizedStringResource("a11y.worst.severity %@", defaultValue: "Worst firing severity now \(severity)",
                            bundle: bundle,
                            comment: "VoiceOver announcement. The argument is an alert severity label, such as Warning.")
  }

  // MARK: Common

  /// The fallback-zone marker shown beside times when the estate time zone is invalid.
  static var tzFallbackMarker: LocalizedStringResource {
    LocalizedStringResource("common.tzFallbackMarker", defaultValue: "TZ not configured — showing UTC", bundle: bundle,
                            comment: "Shown beside estate times when the estate time zone is invalid. Pinned web copy.")
  }
  /// A last-good time that is missing or unparseable.
  static var timeUnknown: LocalizedStringResource {
    LocalizedStringResource("common.timeUnknown", defaultValue: "time unknown", bundle: bundle,
                            comment: "Stands in for a last-good time that is missing. Pinned web copy.")
  }
  /// A time followed by the fallback-zone marker in parentheses.
  static func timeWithFallback(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("common.timeWithFallback %@",
                            defaultValue: "\(time) (TZ not configured — showing UTC)", bundle: bundle,
                            comment: "An estate time shown in UTC because the estate zone is invalid. Pinned web copy.")
  }
  /// "Last good <time>".
  static func lastGood(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("common.lastGood %@", defaultValue: "Last good \(time)", bundle: bundle,
                            comment: "The last time a part had good data. The argument is an estate time. Pinned.")
  }
  /// The last-good time is not known.
  static var lastGoodUnavailable: LocalizedStringResource {
    LocalizedStringResource("common.lastGoodUnavailable", defaultValue: "Last good time unavailable", bundle: bundle,
                            comment: "A part has no known last-good time. Pinned web copy.")
  }
  /// "<source> data is stale — last updated <time>".
  static func sourceStale(_ source: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("common.part.stale %1$@ %2$@",
                            defaultValue: "\(source) data is stale — last updated \(time)", bundle: bundle,
                            comment: "Part headline. First argument a source name, second an estate time. Pinned.")
  }
  /// "<source> unreachable — showing data as of <time>".
  static func sourceUnreachable(_ source: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("common.part.unavailable %1$@ %2$@",
                            defaultValue: "\(source) unreachable — showing data as of \(time)", bundle: bundle,
                            comment: "Part headline. First argument a source name, second an estate time. Pinned.")
  }
  /// "<source> is not configured".
  static func sourceNotConfigured(_ source: String) -> LocalizedStringResource {
    LocalizedStringResource("common.part.notConfigured %@", defaultValue: "\(source) is not configured", bundle: bundle,
                            comment: "Part headline. The argument is a source name. Pinned web copy.")
  }
  /// "<source> data is current".
  static func sourceCurrent(_ source: String) -> LocalizedStringResource {
    LocalizedStringResource("common.part.current %@", defaultValue: "\(source) data is current", bundle: bundle,
                            comment: "Part headline. The argument is a source name. Pinned web copy.")
  }
  /// Headline for a stale part without a source name.
  static func partStale(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("common.part.staleUnnamed %@", defaultValue: "Data is stale — last updated \(time)",
                            bundle: bundle, comment: "Part headline for a nameless part. The argument is an estate time.")
  }
  /// Headline for an unavailable part without a source name.
  static func partUnavailable(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("common.part.unavailableUnnamed %@", defaultValue: "Unavailable — showing data as of \(time)",
                            bundle: bundle, comment: "Part headline for a nameless part. The argument is an estate time.")
  }
  /// Headline for a not-configured part without a source name.
  static var partNotConfigured: LocalizedStringResource {
    LocalizedStringResource("common.part.notConfiguredUnnamed", defaultValue: "This source is not configured",
                            bundle: bundle, comment: "Part headline for a nameless part that is not configured.")
  }
  /// The headline for a part that is not current; `nil` for `.current`.
  static func partHeadline(_ state: PartState, source: LocalizedStringResource?, at time: String)
    -> LocalizedStringResource? {
    let name = source.map { String(localized: $0) }
    switch state {
    case .current: return nil
    case .stale: return name.map { sourceStale($0, time) } ?? partStale(time)
    case .unavailable: return name.map { sourceUnreachable($0, time) } ?? partUnavailable(time)
    case .notConfigured: return name.map { sourceNotConfigured($0) } ?? partNotConfigured
    }
  }
  /// "May be incomplete — showing N".
  static func mayBeIncomplete(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("common.mayBeIncomplete %lld", defaultValue: "May be incomplete — showing \(count)",
                            bundle: bundle, comment: "A list reached its contract cap. The argument is the row count.")
  }
  /// Button that clears every filter.
  static var clearFilters: LocalizedStringResource {
    LocalizedStringResource("common.clearFilters", defaultValue: "Clear filters", bundle: bundle,
                            comment: "Button label: removes every active filter.")
  }
  /// Button that clears every selection in a sheet.
  static var clearAll: LocalizedStringResource {
    LocalizedStringResource("common.clearAll", defaultValue: "Clear all", bundle: bundle,
                            comment: "Button label: clears every selection.")
  }
  /// Button that closes a sheet.
  static var done: LocalizedStringResource {
    LocalizedStringResource("common.done", defaultValue: "Done", bundle: bundle, comment: "Button label: closes a sheet.")
  }
  /// Context-menu item that shares or copies a value.
  static var copyOrShare: LocalizedStringResource {
    LocalizedStringResource("common.copyOrShare", defaultValue: "Copy or share", bundle: bundle,
                            comment: "Context-menu item that opens the share sheet for a value.")
  }
  /// An alert with no attributed target.
  static var noTarget: LocalizedStringResource {
    LocalizedStringResource("common.noTarget", defaultValue: "No target", bundle: bundle,
                            comment: "Stands in for the target of an alert with none. Pinned web copy.")
  }
  /// VoiceOver age of an alert: "started <relative time>".
  static func ageA11y(_ relative: String) -> LocalizedStringResource {
    LocalizedStringResource("common.age.a11y %@", defaultValue: "started \(relative)", bundle: bundle,
                            comment: "VoiceOver label for an alert age. The argument is a relative time, such as 5 minutes ago.")
  }
  /// VoiceOver hint on a row that opens alert detail.
  static var hintOpenAlert: LocalizedStringResource {
    LocalizedStringResource("common.hint.openAlert", defaultValue: "Opens alert details", bundle: bundle,
                            comment: "VoiceOver hint on a row that opens an alert.")
  }
  /// VoiceOver hint on a row that opens target detail.
  static var hintOpenTarget: LocalizedStringResource {
    LocalizedStringResource("common.hint.openTarget", defaultValue: "Opens target details", bundle: bundle,
                            comment: "VoiceOver hint on a row that opens a host or service.")
  }
  /// VoiceOver hint on a lane or row that opens target detail.
  static var opensTargetDetail: LocalizedStringResource {
    LocalizedStringResource("common.opensTargetDetail", defaultValue: "Opens target details", bundle: bundle,
                            comment: "VoiceOver hint on a timeline lane that opens a host or service.")
  }
  /// Source name: Alertmanager.
  static var sourceAlertmanager: LocalizedStringResource {
    LocalizedStringResource("common.source.alertmanager", defaultValue: "Alertmanager", bundle: bundle,
                            comment: "Name of the alert source. Pinned web copy; product name, not translated.")
  }
  /// Source name: vmalert.
  static var sourceVmalert: LocalizedStringResource {
    LocalizedStringResource("common.source.vmalert", defaultValue: "vmalert", bundle: bundle,
                            comment: "Name of the rule source. Pinned web copy; product name, not translated.")
  }
  /// Source name: the estate.
  static var sourceEstate: LocalizedStringResource {
    LocalizedStringResource("common.source.estate", defaultValue: "Estate", bundle: bundle,
                            comment: "Name of the rendered estate as a data source.")
  }
  /// A source that has never succeeded.
  static var noSuccessfulObservation: LocalizedStringResource {
    LocalizedStringResource("common.noSuccessfulObservation", defaultValue: "No successful observation", bundle: bundle,
                            comment: "A source has never returned data. Pinned web copy.")
  }
  /// A stat whose value is unavailable.
  static var statUnavailable: LocalizedStringResource {
    LocalizedStringResource("common.unavailable", defaultValue: "Unavailable", bundle: bundle,
                            comment: "A value that cannot be shown. Pinned web copy.")
  }
  /// A target with no firing alerts.
  static var noTargetAlerts: LocalizedStringResource {
    LocalizedStringResource("common.noTargetAlerts", defaultValue: "No firing alerts attributed to this target.",
                            bundle: bundle, comment: "Empty list of a target's firing alerts. Pinned web copy.")
  }
  /// Generic filtered-empty title.
  static var filteredEmptyTitle: LocalizedStringResource {
    LocalizedStringResource("common.filteredEmpty.title", defaultValue: "Nothing matches these filters", bundle: bundle,
                            comment: "Title shown when active filters hide every row.")
  }
  /// Generic filtered-empty message.
  static var filteredEmptyMessage: LocalizedStringResource {
    LocalizedStringResource("common.filteredEmpty.message", defaultValue: "Clear the filters to see every item.",
                            bundle: bundle, comment: "Message shown when active filters hide every row.")
  }

  // MARK: History failures

  /// A history chart failed with no more specific message.
  static var historyUnavailable: LocalizedStringResource {
    LocalizedStringResource("common.historyUnavailable", defaultValue: "History unavailable", bundle: bundle,
                            comment: "A history chart failed. Pinned web copy.")
  }
  /// The message for a history error code; an unknown code gives `historyUnavailable`.
  static func historyError(code: String) -> LocalizedStringResource {
    switch code {
    case "INVALID_REQUEST":
      LocalizedStringResource("historyError.INVALID_REQUEST", defaultValue: "The request is invalid.", bundle: bundle,
                              comment: "History error message. Pinned web copy.")
    case "QUERY_NOT_FOUND":
      LocalizedStringResource("historyError.QUERY_NOT_FOUND", defaultValue: "The requested history query does not exist.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "TARGET_NOT_FOUND":
      LocalizedStringResource("historyError.TARGET_NOT_FOUND", defaultValue: "The requested target does not exist.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "QUERY_NOT_APPLICABLE":
      LocalizedStringResource("historyError.QUERY_NOT_APPLICABLE",
                              defaultValue: "The history query does not apply to this target.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "RANGE_UNSUPPORTED":
      LocalizedStringResource("historyError.RANGE_UNSUPPORTED",
                              defaultValue: "The requested range is not supported for this query.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "HISTORY_OVERLOADED":
      LocalizedStringResource("historyError.HISTORY_OVERLOADED", defaultValue: "History capacity is temporarily exhausted.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "SOURCE_UNAVAILABLE":
      LocalizedStringResource("historyError.SOURCE_UNAVAILABLE",
                              defaultValue: "The required upstream source is unavailable.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "SOURCE_TIMEOUT":
      LocalizedStringResource("historyError.SOURCE_TIMEOUT", defaultValue: "The history request exceeded its deadline.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "HISTORY_LIMIT_EXCEEDED":
      LocalizedStringResource("historyError.HISTORY_LIMIT_EXCEEDED",
                              defaultValue: "The history result exceeded a safety limit.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "HISTORY_CANCELLED":
      LocalizedStringResource("historyError.HISTORY_CANCELLED", defaultValue: "The history request was cancelled.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "MODEL_CHANGED":
      LocalizedStringResource("historyError.MODEL_CHANGED",
                              defaultValue: "The rendered estate changed while history was loading.",
                              bundle: bundle, comment: "History error message. Pinned web copy.")
    case "INTERNAL_ERROR":
      LocalizedStringResource("historyError.INTERNAL_ERROR", defaultValue: "History unavailable", bundle: bundle,
                              comment: "History error message for an internal error. Pinned web copy.")
    default:
      historyUnavailable
    }
  }
  /// The estate bundle failed to load for an unknown reason.
  static var bundleFailedToLoad: LocalizedStringResource {
    LocalizedStringResource("bundleError.failedToLoad", defaultValue: "Estate bundle failed to load", bundle: bundle,
                            comment: "The estate bundle failed for a reason this build does not know.")
  }
  /// The message for an estate bundle failure; an unknown kind gives `bundleFailedToLoad`.
  static func bundleError(kind: OpenEnum<BundleErrorKind>) -> LocalizedStringResource {
    guard case .known(let known) = kind else { return bundleFailedToLoad }
    switch known {
    case .missing:
      return LocalizedStringResource("bundleError.missing", defaultValue: "The rendered estate bundle is unavailable.",
                                     bundle: bundle, comment: "Estate bundle error message. Pinned web copy.")
    case .unreadable:
      return LocalizedStringResource("bundleError.unreadable", defaultValue: "The rendered estate bundle is unavailable.",
                                     bundle: bundle, comment: "Estate bundle error message. Pinned web copy.")
    case .unparseable:
      return LocalizedStringResource("bundleError.unparseable", defaultValue: "The rendered estate bundle is unavailable.",
                                     bundle: bundle, comment: "Estate bundle error message. Pinned web copy.")
    case .version:
      return LocalizedStringResource("bundleError.version", defaultValue: "The rendered estate bundle is incompatible.",
                                     bundle: bundle, comment: "Estate bundle error message. Pinned web copy.")
    case .structure:
      return LocalizedStringResource("bundleError.structure", defaultValue: "The rendered estate bundle is invalid.",
                                     bundle: bundle, comment: "Estate bundle error message. Pinned web copy.")
    case .incoherent:
      return LocalizedStringResource("bundleError.incoherent", defaultValue: "The rendered estate bundle is incoherent.",
                                     bundle: bundle, comment: "Estate bundle error message. Pinned web copy.")
    }
  }

  // MARK: Pinned overview copy

  /// No firing alerts (only when the alert source is current).
  static var noFiringAlerts: LocalizedStringResource {
    LocalizedStringResource("overview.firing.none", defaultValue: "No firing alerts", bundle: bundle,
                            comment: "Shown only when the alert source is current and nothing fires. Pinned web copy.")
  }
  /// The alert state is not current.
  static var alertStateStale: LocalizedStringResource {
    LocalizedStringResource("overview.firing.stale", defaultValue: "Alert state unavailable or stale", bundle: bundle,
                            comment: "The firing list cannot be trusted as an all-clear. Pinned web copy.")
  }
  /// An alert without a name.
  static var unnamedAlert: LocalizedStringResource {
    LocalizedStringResource("overview.firing.unnamed", defaultValue: "Unnamed alert", bundle: bundle,
                            comment: "Stands in for a missing alert name. Pinned web copy.")
  }
  /// Coverage unavailable, when the contract gives no message.
  static var coverageUnavailableMessage: LocalizedStringResource {
    LocalizedStringResource("overview.stat.coverageUnavailableMessage", defaultValue: "Coverage unavailable.",
                            bundle: bundle, comment: "Coverage stat message when the server gives none. Pinned web copy.")
  }
  /// "Stale — <last good>".
  static func evidenceStale(_ lastGood: String) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.qualifier.stale %@", defaultValue: "Stale — \(lastGood)", bundle: bundle,
                            comment: "Stat qualifier. The argument is the Last good text. Pinned web copy.")
  }
  /// "Not current — <last good>".
  static func evidenceNotCurrent(_ lastGood: String) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.qualifier.notCurrent %@", defaultValue: "Not current — \(lastGood)",
                            bundle: bundle, comment: "Stat qualifier. The argument is the Last good text. Pinned web copy.")
  }
  /// A suppression with no rationale.
  static var noRationale: LocalizedStringResource {
    LocalizedStringResource("overview.noRationale", defaultValue: "— (no rationale recorded)", bundle: bundle,
                            comment: "A suppression has no recorded rationale. Pinned web copy.")
  }
  /// The estate declares no hosts.
  static var noHosts: LocalizedStringResource {
    LocalizedStringResource("overview.noHosts.title", defaultValue: "No hosts in this estate", bundle: bundle,
                            comment: "Empty Overview grid title. Pinned web copy.")
  }
  /// The estate declares no hosts: message.
  static var noHostsMessage: LocalizedStringResource {
    LocalizedStringResource("overview.noHosts.message", defaultValue: "The rendered estate declares no hosts.",
                            bundle: bundle, comment: "Empty Overview grid message. Pinned web copy.")
  }
  /// The paused timeline window is older than the history the range keeps.
  static func pausedWindowOutOfHistory(range: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.outOfHistory %@",
                            defaultValue: "History is only available for the latest \(range); the paused window is older",
                            bundle: bundle, comment: "Timeline notice. The argument is a range such as 24h. Pinned web copy.")
  }

  // MARK: Empty lists

  /// The title for an empty list.
  static func emptyTitle(_ reason: EmptyReason) -> LocalizedStringResource {
    switch reason {
    case .noFiringAlerts: noFiringAlerts
    case .noRules:
      LocalizedStringResource("alerts.catalog.empty.title", defaultValue: "No rules", bundle: bundle,
                              comment: "Empty Catalog tab title.")
    case .noSilences:
      LocalizedStringResource("alerts.silences.empty.title", defaultValue: "No active silences", bundle: bundle,
                              comment: "Empty Silences tab title.")
    case .noHosts: noHosts
    case .noInventory:
      LocalizedStringResource("estate.inventory.empty", defaultValue: "No hosts declared", bundle: bundle,
                              comment: "Empty Inventory title.")
    case .noCoverageRows:
      LocalizedStringResource("empty.noCoverageRows", defaultValue: "No coverage rows", bundle: bundle,
                              comment: "Empty Coverage tab title.")
    case .noFindings:
      LocalizedStringResource("estate.findings.empty", defaultValue: "No findings", bundle: bundle,
                              comment: "Empty Findings tab title.")
    case .noLanes:
      LocalizedStringResource("timeline.empty", defaultValue: "No lanes to show", bundle: bundle,
                              comment: "Empty Timeline title.")
    case .noAlertHistory:
      LocalizedStringResource("empty.noAlertHistory", defaultValue: "No firing history in this range", bundle: bundle,
                              comment: "Alert history chart with no lane for this alert.")
    case .noRelatedAlerts:
      LocalizedStringResource("alertDetail.related.none.title", defaultValue: "No related alerts", bundle: bundle,
                              comment: "Empty related-alerts title.")
    case .noSignals:
      LocalizedStringResource("targetDetail.noSignals", defaultValue: "No live signals", bundle: bundle,
                              comment: "Empty live-signals list on target detail.")
    case .noChecks:
      LocalizedStringResource("targetDetail.noChecks", defaultValue: "No recent checks", bundle: bundle,
                              comment: "Empty recent-checks list on target detail.")
    case .noTargetAlerts: noTargetAlerts
    }
  }
  /// The message under an empty list's title, when the reason has one.
  static func emptyMessage(_ reason: EmptyReason) -> LocalizedStringResource? {
    switch reason {
    case .noFiringAlerts:
      LocalizedStringResource("alerts.firing.empty.message", defaultValue: "All monitored targets are healthy.",
                              bundle: bundle, comment: "Empty Firing tab message.")
    case .noRules:
      LocalizedStringResource("alerts.catalog.empty.message", defaultValue: "No vmalert rules were reported.",
                              bundle: bundle, comment: "Empty Catalog tab message.")
    case .noSilences:
      LocalizedStringResource("alerts.silences.empty.message", defaultValue: "No silences are currently active.",
                              bundle: bundle, comment: "Empty Silences tab message.")
    case .noHosts: noHostsMessage
    case .noRelatedAlerts:
      LocalizedStringResource("alertDetail.related.none.message", defaultValue: "No other alerts are firing on this target.",
                              bundle: bundle, comment: "Empty related-alerts message.")
    case .noInventory, .noCoverageRows, .noFindings, .noLanes, .noAlertHistory, .noSignals, .noChecks,
         .noTargetAlerts:
      nil
    }
  }
}
