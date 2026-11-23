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

  // MARK: Overview

  /// "Time zone: <zone>".
  static func timezone(_ zone: String) -> LocalizedStringResource {
    LocalizedStringResource("overview.timezone %@", defaultValue: "Time zone: \(zone)", bundle: bundle,
                            comment: "Overview header line. The argument is an IANA time zone name.")
  }
  /// "Generated <time>".
  static func generatedAt(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("overview.generatedAt %@", defaultValue: "Generated \(time)", bundle: bundle,
                            comment: "Overview header line. The argument is the server generation time in estate time.")
  }
  /// The stat grid's accessibility label.
  static var estateStatistics: LocalizedStringResource {
    LocalizedStringResource("overview.stats", defaultValue: "Estate statistics", bundle: bundle,
                            comment: "VoiceOver label of the Overview stat cards group.")
  }
  /// Stat card title: Hosts.
  static var statHosts: LocalizedStringResource {
    LocalizedStringResource("overview.stat.hosts", defaultValue: "Hosts", bundle: bundle,
                            comment: "Overview stat card title.")
  }
  /// Stat card title: Services.
  static var statServices: LocalizedStringResource {
    LocalizedStringResource("overview.stat.services", defaultValue: "Services", bundle: bundle,
                            comment: "Overview stat card title.")
  }
  /// Stat card title: Firing alerts.
  static var statFiring: LocalizedStringResource {
    LocalizedStringResource("overview.stat.firing", defaultValue: "Firing alerts", bundle: bundle,
                            comment: "Overview stat card title.")
  }
  /// Stat card title: Coverage.
  static var statCoverage: LocalizedStringResource {
    LocalizedStringResource("overview.stat.coverage", defaultValue: "Coverage", bundle: bundle,
                            comment: "Overview stat card title.")
  }
  /// Stat card title: Engine.
  static var statEngine: LocalizedStringResource {
    LocalizedStringResource("overview.stat.engine", defaultValue: "Engine", bundle: bundle,
                            comment: "Overview stat card title.")
  }
  /// The Hosts card note.
  static var hostsRollup: LocalizedStringResource {
    LocalizedStringResource("overview.stat.hostsRollup", defaultValue: "Worst of each host and its services",
                            bundle: bundle, comment: "Note under the Hosts stat card. Pinned web copy.")
  }
  /// "<status label> <count>".
  static func statusCount(_ label: String, _ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.count %1$@ %2$lld", defaultValue: "\(label) \(count)", bundle: bundle,
                            comment: "A stat count. First argument a status or severity label, second the count.")
  }
  /// "<count> <status label>", the host and service stat order.
  static func countStatus(_ count: Int, _ label: String) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.countStatus %1$lld %2$@", defaultValue: "\(count) \(label)", bundle: bundle,
                            comment: "A host or service stat count. First argument the count, second a status label.")
  }
  /// "Silenced <count>".
  static func silencedCount(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.silenced %lld", defaultValue: "Silenced \(count)", bundle: bundle,
                            comment: "Firing stat: the number of silenced alerts.")
  }
  /// "Inhibited <count>".
  static func inhibitedCount(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.inhibited %lld", defaultValue: "Inhibited \(count)", bundle: bundle,
                            comment: "Firing stat: the number of inhibited alerts.")
  }
  /// Coverage stat title when no value is usable.
  static var coverageUnavailable: LocalizedStringResource {
    LocalizedStringResource("overview.stat.coverageUnavailable", defaultValue: "Coverage unavailable", bundle: bundle,
                            comment: "Coverage stat when the coverage value is unavailable. Pinned web copy.")
  }
  /// "Gaps <count>".
  static func gapsCount(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.gaps %lld", defaultValue: "Gaps \(count)", bundle: bundle,
                            comment: "Coverage stat: the number of coverage gaps.")
  }
  /// "Covered <n> · Extras <n>".
  static func coveredExtras(_ covered: Int, _ extras: Int) -> LocalizedStringResource {
    LocalizedStringResource("overview.stat.coveredExtras %1$lld %2$lld",
                            defaultValue: "Covered \(covered) · Extras \(extras)", bundle: bundle,
                            comment: "Coverage stat detail: covered and extra target counts.")
  }
  /// Engine stat: OK.
  static var engineOK: LocalizedStringResource {
    LocalizedStringResource("overview.stat.engineOK", defaultValue: "Engine OK", bundle: bundle,
                            comment: "Engine stat when the engine reports ok. Pinned web copy.")
  }
  /// Engine stat: degraded.
  static var engineDegraded: LocalizedStringResource {
    LocalizedStringResource("overview.stat.engineDegraded", defaultValue: "Engine degraded", bundle: bundle,
                            comment: "Engine stat when the engine reports problems. Pinned web copy.")
  }
  /// Engine stat: not configured.
  static var engineNotConfigured: LocalizedStringResource {
    LocalizedStringResource("overview.stat.engineNotConfigured", defaultValue: "Engine not configured", bundle: bundle,
                            comment: "Engine stat when the engine source is not configured. Pinned web copy.")
  }
  /// Engine stat: unavailable.
  static var engineUnavailable: LocalizedStringResource {
    LocalizedStringResource("overview.stat.engineUnavailable", defaultValue: "Engine unavailable", bundle: bundle,
                            comment: "Engine stat when no engine value is usable. Pinned web copy.")
  }
  /// "Firing alerts (<count>)".
  static func firingAlertsHeading(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("overview.firing.heading %lld", defaultValue: "Firing alerts (\(count))", bundle: bundle,
                            comment: "Heading of the Overview firing list. The argument is the row count.")
  }
  /// Marker on an acknowledged alert.
  static var acknowledged: LocalizedStringResource {
    LocalizedStringResource("overview.acknowledged", defaultValue: "Acknowledged", bundle: bundle,
                            comment: "Marker on a firing alert that has been acknowledged.")
  }
  /// "Group by".
  static var groupBy: LocalizedStringResource {
    LocalizedStringResource("overview.groupBy", defaultValue: "Group by", bundle: bundle,
                            comment: "Overview grid grouping picker label. Pinned web copy.")
  }
  /// "Sort by".
  static var sortBy: LocalizedStringResource {
    LocalizedStringResource("overview.sortBy", defaultValue: "Sort by", bundle: bundle,
                            comment: "Overview grid sort picker label. Pinned web copy.")
  }
  /// Grouping or sort option: Class.
  static var modeClass: LocalizedStringResource {
    LocalizedStringResource("overview.mode.class", defaultValue: "Class", bundle: bundle,
                            comment: "Group or sort option: by collection class. Pinned web copy.")
  }
  /// Grouping or sort option: Status.
  static var modeStatus: LocalizedStringResource {
    LocalizedStringResource("overview.mode.status", defaultValue: "Status", bundle: bundle,
                            comment: "Group or sort option: by status. Pinned web copy.")
  }
  /// Grouping or sort option: Name.
  static var modeName: LocalizedStringResource {
    LocalizedStringResource("overview.mode.name", defaultValue: "Name", bundle: bundle,
                            comment: "Group or sort option: by host name. Pinned web copy.")
  }
  /// The host is live.
  static var live: LocalizedStringResource {
    LocalizedStringResource("overview.live", defaultValue: "Live", bundle: bundle,
                            comment: "Host liveness: the host answers. Pinned web copy.")
  }
  /// The host is not live.
  static var notLive: LocalizedStringResource {
    LocalizedStringResource("overview.notLive", defaultValue: "Not live", bundle: bundle,
                            comment: "Host liveness: the host does not answer. Pinned web copy.")
  }
  /// Liveness is unknown.
  static var liveUnknown: LocalizedStringResource {
    LocalizedStringResource("overview.liveUnknown", defaultValue: "Liveness unknown", bundle: bundle,
                            comment: "Host liveness is not known. Pinned web copy.")
  }
  /// "<count> hosts" beside a group header.
  static func hostCount(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("overview.group.hostCount %lld", defaultValue: "\(count) hosts", bundle: bundle,
                            comment: "Host count beside an Overview group header.")
  }
  /// The label for a collection class this build does not know.
  static var unknownCollectionClass: LocalizedStringResource {
    LocalizedStringResource("overview.class.unknown", defaultValue: "Host", bundle: bundle,
                            comment: "Group header or class label for a collection class this app does not know.")
  }
  /// The label for a suppression class this build does not know.
  static var unknownSuppressionClass: LocalizedStringResource {
    LocalizedStringResource("overview.suppression.unknown", defaultValue: "Suppressed", bundle: bundle,
                            comment: "Suppression class label for a class this app does not know.")
  }

  // MARK: Overview VoiceOver labels

  /// "Host <name>, <status word>".
  static func a11yHost(_ name: String, _ status: String) -> LocalizedStringResource {
    LocalizedStringResource("a11y.host %1$@ %2$@", defaultValue: "Host \(name), \(status)", bundle: bundle,
                            comment: "VoiceOver label of a host cell. First argument the host name, second a status word.")
  }
  /// "<host> / <service>, <status word>".
  static func a11yService(_ host: String, _ service: String, _ status: String) -> LocalizedStringResource {
    LocalizedStringResource("a11y.service %1$@ %2$@ %3$@", defaultValue: "\(host) / \(service), \(status)",
                            bundle: bundle,
                            comment: "VoiceOver label of a service. Host name, service name, then a status word.")
  }
  /// "<label> — <detail>".
  static func a11yWithDetail(_ label: String, _ detail: String) -> LocalizedStringResource {
    LocalizedStringResource("a11y.withDetail %1$@ %2$@", defaultValue: "\(label) — \(detail)", bundle: bundle,
                            comment: "A VoiceOver label followed by its reason or suppression detail.")
  }
  /// "<suppression class>: <rationale>".
  static func a11ySuppression(_ suppressionClass: String, _ rationale: String) -> LocalizedStringResource {
    LocalizedStringResource("a11y.suppression %1$@ %2$@", defaultValue: "\(suppressionClass): \(rationale)",
                            bundle: bundle, comment: "Suppression detail: the suppression class then its rationale.")
  }
  /// "<n> of <total> services <status word>".
  static func a11yRollupReason(_ contributing: String, _ total: String, _ status: String) -> LocalizedStringResource {
    LocalizedStringResource("a11y.rollupReason %1$@ %2$@ %3$@",
                            defaultValue: "\(contributing) of \(total) services \(status)", bundle: bundle,
                            comment: "Why a host reads worse than itself: contributing count, service total, status word.")
  }
  /// The lower-case status word VoiceOver labels use.
  static func a11yStatusWord(_ status: TargetStatus) -> LocalizedStringResource {
    switch status {
    case .ok:
      LocalizedStringResource("a11y.status.ok", defaultValue: "OK", bundle: bundle, comment: "Status word in a VoiceOver label.")
    case .warning:
      LocalizedStringResource("a11y.status.warning", defaultValue: "warning", bundle: bundle,
                              comment: "Status word in a VoiceOver label.")
    case .critical:
      LocalizedStringResource("a11y.status.critical", defaultValue: "critical", bundle: bundle,
                              comment: "Status word in a VoiceOver label.")
    case .unknown:
      LocalizedStringResource("a11y.status.unknown", defaultValue: "unknown", bundle: bundle,
                              comment: "Status word in a VoiceOver label.")
    case .suppressed:
      LocalizedStringResource("a11y.status.suppressed", defaultValue: "suppressed", bundle: bundle,
                              comment: "Status word in a VoiceOver label.")
    }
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

// MARK: Alerts

extension MonitoringStrings {
  /// The accessibility label of the Firing / Catalog / Silences picker.
  static var alertsTabsLabel: LocalizedStringResource {
    LocalizedStringResource("alerts.tabs", defaultValue: "Alert views", bundle: bundle,
                            comment: "Accessibility label of the Alerts tab picker.")
  }
  /// One Alerts tab title.
  static func alertsTab(_ tab: AlertsTab) -> LocalizedStringResource {
    switch tab {
    case .firing:
      LocalizedStringResource("alerts.tab.firing", defaultValue: "Firing", bundle: bundle,
                              comment: "Alerts tab: currently firing alerts. Pinned web copy.")
    case .catalog:
      LocalizedStringResource("alerts.tab.catalog", defaultValue: "Catalog", bundle: bundle,
                              comment: "Alerts tab: every alerting rule. Pinned web copy.")
    case .silences:
      LocalizedStringResource("alerts.tab.silences", defaultValue: "Silences", bundle: bundle,
                              comment: "Alerts tab: active silences. Pinned web copy.")
    }
  }
  /// "Filters" with no active filter, otherwise "Filters (N)".
  static func filtersButton(_ count: Int) -> LocalizedStringResource {
    if count == 0 {
      LocalizedStringResource("alerts.filters", defaultValue: "Filters", bundle: bundle,
                              comment: "Filter button and sheet title with no active filter.")
    } else {
      LocalizedStringResource("alerts.filters %lld", defaultValue: "Filters (\(count))", bundle: bundle,
                              comment: "Filter button and sheet title. The argument is the number of active filter values.")
    }
  }
  /// The facet sheet title: the same text as the filter button.
  static func filtersTitle(_ count: Int) -> LocalizedStringResource { filtersButton(count) }
  /// VoiceOver value of the filter button: "3 active".
  static func activeFilterCount(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("alerts.filters.active %lld", defaultValue: "\(count) active", bundle: bundle,
                            comment: "VoiceOver value of the filter button: the number of active filter values.")
  }
  /// "Showing 4 of 12 firing alerts".
  static func filtersSummary(_ shown: Int, _ total: Int) -> LocalizedStringResource {
    LocalizedStringResource("alerts.filters.summary %1$lld %2$lld",
                            defaultValue: "Showing \(shown) of \(total) firing alerts", bundle: bundle,
                            comment: "Active-filters row: shown rows, then the total firing alert rows.")
  }
  /// One facet section title in the filter sheet.
  static func facetTitle(_ facet: Facet) -> LocalizedStringResource {
    switch facet {
    case .severity:
      LocalizedStringResource("alerts.facet.severity", defaultValue: "Severity", bundle: bundle,
                              comment: "Filter facet title. Pinned web copy.")
    case .state:
      LocalizedStringResource("alerts.facet.state", defaultValue: "State", bundle: bundle,
                              comment: "Filter facet title. Pinned web copy.")
    case .group:
      LocalizedStringResource("alerts.facet.group", defaultValue: "Group", bundle: bundle,
                              comment: "Filter facet title. Pinned web copy.")
    case .hostService:
      LocalizedStringResource("alerts.facet.hostService", defaultValue: "Host / Service", bundle: bundle,
                              comment: "Filter facet title. Pinned web copy.")
    case .ruleFamily:
      LocalizedStringResource("alerts.facet.ruleFamily", defaultValue: "Rule family", bundle: bundle,
                              comment: "Filter facet title. Pinned web copy.")
    case .ack:
      LocalizedStringResource("alerts.facet.ack", defaultValue: "Acknowledged", bundle: bundle,
                              comment: "Filter facet title. Pinned web copy.")
    }
  }
  /// The acknowledged option of the ack facet.
  static var facetAcked: LocalizedStringResource {
    LocalizedStringResource("alerts.facet.acked", defaultValue: "Acked", bundle: bundle,
                            comment: "Ack facet option: acknowledged alerts. Pinned web copy.")
  }
  /// The not-acknowledged option of the ack facet.
  static var facetUnacked: LocalizedStringResource {
    LocalizedStringResource("alerts.facet.unacked", defaultValue: "Not acked", bundle: bundle,
                            comment: "Ack facet option: unacknowledged alerts. Pinned web copy.")
  }
  /// Filtered-empty title on the Firing tab.
  static var firingFilteredTitle: LocalizedStringResource {
    LocalizedStringResource("alerts.firing.filtered.title", defaultValue: "No alerts match these filters",
                            bundle: bundle, comment: "Firing tab when the filters hide every alert. Pinned web copy.")
  }
  /// Filtered-empty message on the Firing tab.
  static var firingFilteredMessage: LocalizedStringResource {
    LocalizedStringResource("alerts.firing.filtered.message", defaultValue: "Clear the filters to see all firing alerts.",
                            bundle: bundle, comment: "Firing tab when the filters hide every alert.")
  }
  /// Title when there are no alert rows and the alert evidence is not current.
  static var firingUnavailableTitle: LocalizedStringResource {
    LocalizedStringResource("alerts.firing.unavailable.title", defaultValue: "Firing alerts unavailable",
                            bundle: bundle, comment: "Firing tab with no rows while a source is degraded. Pinned web copy.")
  }
  /// Message when there are no alert rows and the alert evidence is not current.
  static var firingUnavailableMessage: LocalizedStringResource {
    LocalizedStringResource("alerts.firing.unavailable.message",
                            defaultValue: "A data source is degraded — see the status notice above. This is not an all-clear.",
                            bundle: bundle, comment: "Firing tab with no rows while a source is degraded. Pinned web copy.")
  }
  /// An alert that reached no receiver.
  static var noReceivers: LocalizedStringResource {
    LocalizedStringResource("alerts.noReceivers", defaultValue: "No receivers matched", bundle: bundle,
                            comment: "Firing row when the alert reached no receiver. Pinned web copy.")
  }
  /// The acknowledged marker on a firing row.
  static var acked: LocalizedStringResource {
    LocalizedStringResource("alerts.acked", defaultValue: "Acked", bundle: bundle,
                            comment: "Marker on an acknowledged alert row. Pinned web copy.")
  }
  /// The raw delivery state word beside the suppressed label.
  static var stateSilenced: LocalizedStringResource {
    LocalizedStringResource("alerts.state.silenced", defaultValue: "Silenced", bundle: bundle,
                            comment: "Delivery state word shown beside the Suppressed label.")
  }
  /// The raw delivery state word beside the suppressed label.
  static var stateInhibited: LocalizedStringResource {
    LocalizedStringResource("alerts.state.inhibited", defaultValue: "Inhibited", bundle: bundle,
                            comment: "Delivery state word shown beside the Suppressed label.")
  }

  // MARK: Catalog and Silences

  /// The outline marker on a deadman (heartbeat) rule.
  static var catalogDeadman: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.deadman", defaultValue: "deadman", bundle: bundle,
                            comment: "Outline label beside a heartbeat rule's name in the catalog. Pinned web copy.")
  }
  /// Label beside a rule's health status.
  static var catalogHealth: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.health", defaultValue: "Health", bundle: bundle,
                            comment: "Label beside a rule's health status in the catalog.")
  }
  /// Label beside a rule's last evaluation error.
  static var catalogLastError: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.lastError", defaultValue: "Last error", bundle: bundle,
                            comment: "Label beside an unhealthy rule's last evaluation error text.")
  }
  /// Label beside a rule's group name.
  static var catalogGroup: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.group", defaultValue: "Group", bundle: bundle,
                            comment: "Label beside a rule's group name in the catalog.")
  }
  /// Label beside a rule's family.
  static var catalogFamily: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.family", defaultValue: "Family", bundle: bundle,
                            comment: "Label beside a rule's family in the catalog.")
  }
  /// Label beside a rule's state word.
  static var catalogState: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.state", defaultValue: "State", bundle: bundle,
                            comment: "Label beside a rule's state word in the catalog.")
  }
  /// Label beside a rule's last evaluation time.
  static var catalogLastEvaluation: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.lastEvaluation", defaultValue: "Last evaluation", bundle: bundle,
                            comment: "Label beside the time a rule was last evaluated.")
  }
  /// VoiceOver text for one catalog rule.
  static func catalogRuleA11y(_ name: String, _ health: String, _ group: String, _ family: String, _ state: String,
                              _ evaluated: String) -> LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.a11y %1$@ %2$@ %3$@ %4$@ %5$@ %6$@",
                            defaultValue: "\(name), \(health), group \(group), family \(family), state \(state), last evaluated \(evaluated)",
                            bundle: bundle, comment: "VoiceOver text for one alert rule: name, health word, group, family, state, last evaluation time.")
  }
  /// VoiceOver suffix: the rule is the heartbeat.
  static var catalogDeadmanA11y: LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.a11y.deadman", defaultValue: "deadman", bundle: bundle,
                            comment: "VoiceOver word inserted after a heartbeat rule's name.")
  }
  /// VoiceOver suffix: the rule's last evaluation error.
  static func catalogErrorA11y(_ error: String) -> LocalizedStringResource {
    LocalizedStringResource("alerts.catalog.a11y.error %@", defaultValue: "error \(error)", bundle: bundle,
                            comment: "VoiceOver suffix carrying an unhealthy rule's last error text.")
  }
  /// Label beside a silence's matchers.
  static var silenceMatchers: LocalizedStringResource {
    LocalizedStringResource("alerts.silences.matchers", defaultValue: "Matchers", bundle: bundle,
                            comment: "Label above a silence's matcher expressions.")
  }
  /// Label beside a silence's creator.
  static var silenceCreatedBy: LocalizedStringResource {
    LocalizedStringResource("alerts.silences.createdBy", defaultValue: "Created by", bundle: bundle,
                            comment: "Label beside the name of whoever created a silence.")
  }
  /// Label beside a silence's comment.
  static var silenceComment: LocalizedStringResource {
    LocalizedStringResource("alerts.silences.comment", defaultValue: "Comment", bundle: bundle,
                            comment: "Label beside a silence's comment text.")
  }
  /// Label beside a silence's start time.
  static var silenceStarts: LocalizedStringResource {
    LocalizedStringResource("alerts.silences.starts", defaultValue: "Starts", bundle: bundle,
                            comment: "Label beside the time a silence starts.")
  }
  /// Label beside a silence's end time.
  static var silenceEnds: LocalizedStringResource {
    LocalizedStringResource("alerts.silences.ends", defaultValue: "Ends", bundle: bundle,
                            comment: "Label beside the time a silence ends.")
  }
  /// VoiceOver text for one silence.
  static func silenceA11y(_ state: String, _ matchers: String, _ creator: String, _ comment: String, _ start: String,
                          _ end: String) -> LocalizedStringResource {
    LocalizedStringResource("alerts.silences.a11y %1$@ %2$@ %3$@ %4$@ %5$@ %6$@",
                            defaultValue: "Silence, \(state), matchers \(matchers), by \(creator), \(comment), from \(start) until \(end)",
                            bundle: bundle, comment: "VoiceOver text for one silence: state word, matchers, creator, comment, start and end times.")
  }

  // MARK: Charts

  /// A chart's title, from what it reads. Never contains a target id.
  static func chartTitle(_ source: ChartSource) -> LocalizedStringResource {
    switch source {
    case .target(_, let query): chartTitle(query: query.rawValue)
    case .estate(let query): chartTitle(query: query.rawValue)
    case .alerts:
      LocalizedStringResource("chart.title.alerts", defaultValue: "Firing history", bundle: bundle,
                              comment: "Title of the alert history chart.")
    case .checks:
      LocalizedStringResource("chart.title.checks", defaultValue: "Check latency", bundle: bundle,
                              comment: "Title of an endpoint check latency chart.")
    }
  }
  /// A chart's title from a history query id.
  static func chartTitle(query: String) -> LocalizedStringResource {
    switch query {
    case "host.cpu.utilization":
      LocalizedStringResource("chart.title.host.cpu.utilization", defaultValue: "CPU utilization", bundle: bundle,
                              comment: "Title of the host CPU utilization chart.")
    case "host.memory.utilization":
      LocalizedStringResource("chart.title.host.memory.utilization", defaultValue: "Memory utilization",
                              bundle: bundle, comment: "Title of the host memory utilization chart.")
    case "host.disk.utilization":
      LocalizedStringResource("chart.title.host.disk.utilization", defaultValue: "Disk utilization", bundle: bundle,
                              comment: "Title of the host disk utilization chart.")
    case "host.load.1m":
      LocalizedStringResource("chart.title.host.load.1m", defaultValue: "Load (1 minute)", bundle: bundle,
                              comment: "Title of the host one-minute load average chart.")
    case "estate.liveness":
      LocalizedStringResource("chart.title.estate.liveness", defaultValue: "Liveness", bundle: bundle,
                              comment: "Title of the liveness chart (live or down over time).")
    case "service.deep-health":
      LocalizedStringResource("chart.title.service.deep-health", defaultValue: "Deep health", bundle: bundle,
                              comment: "Title of the service deep-health chart.")
    case "service.backup-age":
      LocalizedStringResource("chart.title.service.backup-age", defaultValue: "Backup age", bundle: bundle,
                              comment: "Title of the service backup age chart.")
    case "endpoint.check.latency":
      chartTitle(.checks(endpoint: ""))
    default:
      LocalizedStringResource("chart.title.generic", defaultValue: "History", bundle: bundle,
                              comment: "Title of a history chart whose query this build does not name.")
    }
  }
  /// The unit shown under a chart title.
  static func chartUnit(_ unit: MetricUnit) -> LocalizedStringResource {
    switch unit {
    case .state:
      LocalizedStringResource("chart.unit.state", defaultValue: "State", bundle: bundle,
                              comment: "Chart unit: a state such as live or down.")
    case .percent:
      LocalizedStringResource("chart.unit.percent", defaultValue: "Percent", bundle: bundle, comment: "Chart unit.")
    case .count:
      LocalizedStringResource("chart.unit.count", defaultValue: "Count", bundle: bundle, comment: "Chart unit.")
    case .seconds:
      LocalizedStringResource("chart.unit.seconds", defaultValue: "Seconds", bundle: bundle, comment: "Chart unit.")
    case .milliseconds:
      LocalizedStringResource("chart.unit.milliseconds", defaultValue: "Milliseconds", bundle: bundle,
                              comment: "Chart unit.")
    case .bytes:
      LocalizedStringResource("chart.unit.bytes", defaultValue: "Bytes", bundle: bundle, comment: "Chart unit.")
    case .scalar:
      LocalizedStringResource("chart.unit.scalar", defaultValue: "Value", bundle: bundle,
                              comment: "Chart unit: a plain number.")
    }
  }
  /// The short range label on a chart's range picker.
  static func chartRange(_ range: RangeID) -> LocalizedStringResource {
    switch range {
    case .h1: LocalizedStringResource("chart.range.h1", defaultValue: "1h", bundle: bundle, comment: "Range: one hour.")
    case .h6: LocalizedStringResource("chart.range.h6", defaultValue: "6h", bundle: bundle, comment: "Range: six hours.")
    case .h24:
      LocalizedStringResource("chart.range.h24", defaultValue: "24h", bundle: bundle, comment: "Range: 24 hours.")
    case .d7: LocalizedStringResource("chart.range.d7", defaultValue: "7d", bundle: bundle, comment: "Range: seven days.")
    }
  }
  /// The spoken range label (VoiceOver).
  static func chartRangeSpoken(_ range: RangeID) -> LocalizedStringResource {
    switch range {
    case .h1:
      LocalizedStringResource("chart.range.spoken.h1", defaultValue: "1 hour", bundle: bundle,
                              comment: "Spoken range: one hour.")
    case .h6:
      LocalizedStringResource("chart.range.spoken.h6", defaultValue: "6 hours", bundle: bundle,
                              comment: "Spoken range: six hours.")
    case .h24:
      LocalizedStringResource("chart.range.spoken.h24", defaultValue: "24 hours", bundle: bundle,
                              comment: "Spoken range: 24 hours.")
    case .d7:
      LocalizedStringResource("chart.range.spoken.d7", defaultValue: "7 days", bundle: bundle,
                              comment: "Spoken range: seven days.")
    }
  }
  /// The range picker's accessibility label.
  static var chartRangeLabel: LocalizedStringResource {
    LocalizedStringResource("chart.range.label", defaultValue: "Range", bundle: bundle,
                            comment: "Label of a chart's range picker.")
  }
  /// The readout with no selection: "Latest: <value>".
  static func chartLatest(_ value: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.latest %@", defaultValue: "Latest: \(value)", bundle: bundle,
                            comment: "Chart readout with no selection. The argument is a value with its unit.")
  }
  /// The readout: "<value> at <time>".
  static func chartReadout(_ value: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.readout %1$@ %2$@", defaultValue: "\(value) at \(time)", bundle: bundle,
                            comment: "Chart readout: a value with its unit, then an estate time.")
  }
  /// An interval readout: "<state> from <start> to <end>".
  static func chartIntervalReadout(_ state: String, _ start: String, _ end: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.readout.interval %1$@ %2$@ %3$@", defaultValue: "\(state) from \(start) to \(end)",
                            bundle: bundle, comment: "Chart readout for an interval: a state word and two estate times.")
  }
  /// The stale marker text.
  static var chartStale: LocalizedStringResource {
    LocalizedStringResource("chart.stale", defaultValue: "Stale", bundle: bundle,
                            comment: "Marker on a chart whose data is stale.")
  }
  /// "Data as of <time>".
  static func chartDataAsOf(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.dataAsOf %@", defaultValue: "Data as of \(time)", bundle: bundle,
                            comment: "Beside the stale marker. The argument is an estate time.")
  }
  /// A loaded chart with nothing to draw.
  static var chartNoData: LocalizedStringResource {
    LocalizedStringResource("chart.noData", defaultValue: "No data in this range", bundle: bundle,
                            comment: "A history chart loaded but has no points in the range.")
  }
  /// Alert detail: no history lane matches the alert.
  static func chartNoFiringHistory(_ range: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.noFiringHistory %@", defaultValue: "No firing history in the last \(range)",
                            bundle: bundle, comment: "Alert history chart with no matching lane. The argument is a spoken range, such as 24 hours.")
  }
  /// The overloaded wait.
  static func chartRetryingIn(_ seconds: Int) -> LocalizedStringResource {
    LocalizedStringResource("chart.retryingIn %lld", defaultValue: "Retrying in \(seconds) s", bundle: bundle,
                            comment: "History is overloaded; the chart retries after the given number of seconds.")
  }
  /// "Show <range>" (a shorter range the server supports).
  static func chartShowRange(_ range: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.showRange %@", defaultValue: "Show \(range)", bundle: bundle,
                            comment: "Button switching a chart to a supported range, such as 6h.")
  }
  /// The Retry button.
  static var chartRetry: LocalizedStringResource {
    LocalizedStringResource("chart.retry", defaultValue: "Retry", bundle: bundle,
                            comment: "Button that refetches a failed chart.")
  }
  /// The failure element's spoken text: "<title>: <message>".
  static func chartFailureA11y(_ title: String, _ message: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.failure.a11y %1$@ %2$@", defaultValue: "\(title): \(message)", bundle: bundle,
                            comment: "VoiceOver text for a failed chart: its title, then the failure message.")
  }
  /// The refreshing indicator's label.
  static var chartRefreshing: LocalizedStringResource {
    LocalizedStringResource("chart.refreshing", defaultValue: "Refreshing", bundle: bundle,
                            comment: "Shown while a chart refetches; the last data stays visible.")
  }
  /// The loading placeholder's label.
  static var chartLoading: LocalizedStringResource {
    LocalizedStringResource("chart.loading", defaultValue: "Loading history", bundle: bundle,
                            comment: "Shown while a chart loads for the first time.")
  }
  /// Summary: minimum, maximum and latest values.
  static func chartSummaryValues(_ minimum: String, _ maximum: String, _ latest: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.summary.values %1$@ %2$@ %3$@",
                            defaultValue: "minimum \(minimum), maximum \(maximum), latest \(latest)", bundle: bundle,
                            comment: "Part of a chart's spoken summary: three values with units.")
  }
  /// Summary: no values in the range.
  static var chartSummaryNoValues: LocalizedStringResource {
    LocalizedStringResource("chart.summary.noValues", defaultValue: "no values", bundle: bundle,
                            comment: "Part of a chart's spoken summary when the range has no values.")
  }
  /// Summary: gap count.
  static func chartSummaryGaps(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("chart.summary.gaps %lld", defaultValue: "with \(count) gaps", bundle: bundle,
                            comment: "Part of a chart's spoken summary: the number of gaps in the data.")
  }
  /// Summary: the data is stale.
  static var chartSummaryStale: LocalizedStringResource {
    LocalizedStringResource("chart.summary.stale", defaultValue: "stale", bundle: bundle,
                            comment: "Part of a chart's spoken summary when the data is stale.")
  }
  /// Summary: problem intervals.
  static func chartSummaryProblems(_ list: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.summary.problems %@", defaultValue: "problem intervals: \(list)", bundle: bundle,
                            comment: "Part of a chart's spoken summary: a list of time spans.")
  }
  /// Summary: no problem intervals.
  static var chartSummaryNoProblems: LocalizedStringResource {
    LocalizedStringResource("chart.summary.noProblems", defaultValue: "no problem intervals", bundle: bundle,
                            comment: "Part of a state or interval chart's spoken summary.")
  }
  /// One time span: "<start> to <end>".
  static func chartSpan(_ start: String, _ end: String) -> LocalizedStringResource {
    LocalizedStringResource("chart.span %1$@ %2$@", defaultValue: "\(start) to \(end)", bundle: bundle,
                            comment: "A time span in a chart summary: two estate times.")
  }
  /// Audio graph axis title for time.
  static var chartAxisTime: LocalizedStringResource {
    LocalizedStringResource("chart.axis.time", defaultValue: "Time", bundle: bundle, comment: "Chart time axis title.")
  }
  /// Audio graph axis title for a state category.
  static var chartAxisState: LocalizedStringResource {
    LocalizedStringResource("chart.axis.state", defaultValue: "State", bundle: bundle,
                            comment: "Chart category axis title for live/down or firing/failed states.")
  }
  /// Liveness band words.
  static var chartStateLive: LocalizedStringResource {
    LocalizedStringResource("chart.state.live", defaultValue: "Live", bundle: bundle,
                            comment: "Liveness chart: the target was live.")
  }
  static var chartStateDown: LocalizedStringResource {
    LocalizedStringResource("chart.state.down", defaultValue: "Down", bundle: bundle,
                            comment: "Liveness chart: the target was down.")
  }
  /// An endpoint check that failed.
  static var chartCheckFailed: LocalizedStringResource {
    LocalizedStringResource("chart.check.failed", defaultValue: "Failed check", bundle: bundle,
                            comment: "Endpoint check latency chart: a check that failed.")
  }
}

// MARK: Alert detail

extension MonitoringStrings {
  /// Navigation title when the alert name is unknown.
  static var alertTitleFallback: LocalizedStringResource {
    LocalizedStringResource("alertDetail.titleFallback", defaultValue: "Alert", bundle: bundle,
                            comment: "Alert detail title when the alert name is unknown. Pinned web copy.")
  }
  /// Label beside the alert's start time.
  static var alertStarted: LocalizedStringResource {
    LocalizedStringResource("alertDetail.started", defaultValue: "Started", bundle: bundle,
                            comment: "Label beside the time an alert started firing.")
  }
  /// An alert whose start time cannot be read.
  static var startUnavailable: LocalizedStringResource {
    LocalizedStringResource("overview.startUnavailable", defaultValue: "Start time unavailable", bundle: bundle,
                            comment: "Shown when an alert's start time cannot be parsed. Pinned web copy.")
  }
  /// Acknowledgement section header.
  static var ackHeader: LocalizedStringResource {
    LocalizedStringResource("alertDetail.ack", defaultValue: "Acknowledgement", bundle: bundle,
                            comment: "Header of the acknowledgement section on alert detail.")
  }
  /// The alert has been acknowledged.
  static var ackAcknowledged: LocalizedStringResource {
    LocalizedStringResource("alertDetail.ack.acknowledged", defaultValue: "Acknowledged", bundle: bundle,
                            comment: "Alert detail: the alert has been acknowledged.")
  }
  /// The alert has not been acknowledged.
  static var ackNotAcknowledged: LocalizedStringResource {
    LocalizedStringResource("alertDetail.ack.notAcknowledged", defaultValue: "Not acknowledged", bundle: bundle,
                            comment: "Alert detail: nobody has acknowledged the alert.")
  }
  /// Label beside who acknowledged the alert.
  static var ackBy: LocalizedStringResource {
    LocalizedStringResource("alertDetail.ack.by", defaultValue: "By", bundle: bundle,
                            comment: "Label beside the name of whoever acknowledged the alert. Pinned web copy.")
  }
  /// Label beside when the alert was acknowledged.
  static var ackAt: LocalizedStringResource {
    LocalizedStringResource("alertDetail.ack.at", defaultValue: "At", bundle: bundle,
                            comment: "Label beside the time the alert was acknowledged. Pinned web copy.")
  }
  /// Label beside the acknowledgement note.
  static var ackNote: LocalizedStringResource {
    LocalizedStringResource("alertDetail.ack.note", defaultValue: "Note", bundle: bundle,
                            comment: "Label beside the acknowledgement note. Pinned web copy.")
  }
  /// Labels and annotations section header.
  static var labelsHeader: LocalizedStringResource {
    LocalizedStringResource("alertDetail.labels", defaultValue: "Labels and annotations", bundle: bundle,
                            comment: "Header of the labels and annotations section. Pinned web copy.")
  }
  /// The tag after an annotation key.
  static var annotationTag: LocalizedStringResource {
    LocalizedStringResource("alertDetail.annotationTag", defaultValue: "annotation", bundle: bundle,
                            comment: "Tag shown after an annotation key to tell it from a label. Pinned web copy.")
  }
  /// An annotation key followed by its tag.
  static func annotationKey(_ key: String) -> LocalizedStringResource {
    LocalizedStringResource("alertDetail.annotationKey %@", defaultValue: "\(key) (annotation)", bundle: bundle,
                            comment: "An annotation key followed by the word annotation. The argument is the key.")
  }
  /// Firing history section header.
  static var historyHeader: LocalizedStringResource {
    LocalizedStringResource("alertDetail.history", defaultValue: "Firing history", bundle: bundle,
                            comment: "Header of the firing history chart section. Pinned web copy.")
  }
  /// Related alerts section header.
  static var relatedHeader: LocalizedStringResource {
    LocalizedStringResource("alertDetail.related", defaultValue: "Related alerts on this target", bundle: bundle,
                            comment: "Header of the related alerts section. Pinned web copy.")
  }
  /// Related alerts: the alert has no target.
  static var relatedNoTargetMessage: LocalizedStringResource {
    LocalizedStringResource("alertDetail.related.noTarget.message",
                            defaultValue: "This alert is not attributed to a host, service, or endpoint, so it has no related alerts.",
                            bundle: bundle, comment: "Related alerts for an alert with no target. Pinned web copy.")
  }
  /// Matching silences section header.
  static var silencesHeader: LocalizedStringResource {
    LocalizedStringResource("alertDetail.silences", defaultValue: "Matching silences", bundle: bundle,
                            comment: "Header of the silences that match the alert. Pinned web copy.")
  }
  /// Silences named by the alert but absent from the snapshot.
  static func silencesMissing(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("alertDetail.silences.missing %lld",
                            defaultValue: "\(count) referenced silences not present in the current silences snapshot.",
                            bundle: bundle, comment: "Count of silence ids the alert names that are not in the silences list. Pinned web copy.")
  }
  /// A silence's time window.
  static func silenceWindow(_ start: String, _ end: String) -> LocalizedStringResource {
    LocalizedStringResource("alertDetail.silence.window %1$@ %2$@", defaultValue: "\(start) – \(end)", bundle: bundle,
                            comment: "A silence's time window: start and end in the estate time zone.")
  }
  /// Label beside a silence's window.
  static var silenceWindowLabel: LocalizedStringResource {
    LocalizedStringResource("alertDetail.silence.windowLabel", defaultValue: "Window", bundle: bundle,
                            comment: "Label beside a silence's start and end time.")
  }
  /// Routing section header.
  static var routingHeader: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing", defaultValue: "Routing", bundle: bundle,
                            comment: "Header of the routing section on alert detail. Pinned web copy.")
  }
  static var routingPolicy: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.policy", defaultValue: "Severity policy", bundle: bundle,
                            comment: "Routing row label: the response policy for the severity. Pinned web copy.")
  }
  static var routingChannels: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.channels", defaultValue: "Channels", bundle: bundle,
                            comment: "Routing row label: notification channels. Pinned web copy.")
  }
  static var routingRepeat: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.repeat", defaultValue: "Repeat interval", bundle: bundle,
                            comment: "Routing row label: how often a notification repeats. Pinned web copy.")
  }
  static var routingGroupWindow: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.groupWindow", defaultValue: "Group window", bundle: bundle,
                            comment: "Routing row label: the grouping window. Pinned web copy.")
  }
  static var routingQuietHours: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.quietHours", defaultValue: "Bypasses quiet hours", bundle: bundle,
                            comment: "Routing row label: whether quiet hours are bypassed. Pinned web copy.")
  }
  static var routingSendsResolved: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.sendsResolved", defaultValue: "Sends resolved", bundle: bundle,
                            comment: "Routing row label: whether a resolved notification is sent. Pinned web copy.")
  }
  static var routingWebhookMirror: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.webhookMirror", defaultValue: "Webhook mirror", bundle: bundle,
                            comment: "Routing row label: the webhook mirror policy. Pinned web copy.")
  }
  /// A yes value in a routing row.
  static var routingYes: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.answerYes", defaultValue: "yes", bundle: bundle,
                            comment: "A routing row value meaning yes. Pinned web copy.")
  }
  /// A no value in a routing row.
  static var routingNo: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.answerNo", defaultValue: "no", bundle: bundle,
                            comment: "A routing row value meaning no. Pinned web copy.")
  }
  static var routingHeartbeat: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.heartbeat",
                            defaultValue: "This is the heartbeat. It is not routed by severity: it goes to the external deadman receiver, which raises the alarm when the heartbeat stops arriving.",
                            bundle: bundle, comment: "Routing explanation for the heartbeat alert. Pinned web copy.")
  }
  static func routingUnmatched(_ severity: String, _ version: Int) -> LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.unmatched %1$@ %2$lld",
                            defaultValue: "No routing policy defined for severity \(severity) in the vendored taxonomy (contract v\(version)).",
                            bundle: bundle, comment: "Routing for a severity the taxonomy does not define. Arguments: the raw severity and the contract version. Pinned web copy.")
  }
  static var routingExpected: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.expected", defaultValue: "Expected receivers", bundle: bundle,
                            comment: "Header for the receivers the estate declares for this severity.")
  }
  static var routingActual: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.actual", defaultValue: "Actual receivers", bundle: bundle,
                            comment: "Header for the receivers Alertmanager matched.")
  }
  static var routingNotDeclared: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.notDeclared",
                            defaultValue: "Routing for this severity is not declared in the estate.", bundle: bundle,
                            comment: "The estate declares no routing override for this severity.")
  }
  static var routingMismatch: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.mismatch", defaultValue: "Routing mismatch", bundle: bundle,
                            comment: "Status label: the actual receivers differ from the expected ones.")
  }
  static func routingMissing(_ names: String) -> LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.missing %@", defaultValue: "Expected but not reached: \(names)",
                            bundle: bundle, comment: "Receivers the estate expected that the alert did not reach. The argument is a list of names.")
  }
  static var routingNoReceivers: LocalizedStringResource {
    LocalizedStringResource("alertDetail.routing.noReceivers", defaultValue: "This alert reached no receivers.",
                            bundle: bundle, comment: "Routing mismatch detail: the alert reached no receivers at all.")
  }
  /// The alert is not in current data.
  static var noLongerActive: LocalizedStringResource {
    LocalizedStringResource("alertDetail.noLongerActive", defaultValue: "No longer active", bundle: bundle,
                            comment: "Status label for an alert that is not in current data.")
  }
  static var noLongerFiringTitle: LocalizedStringResource {
    LocalizedStringResource("alertDetail.noLongerFiring.title", defaultValue: "This alert is no longer firing",
                            bundle: bundle, comment: "Title of the banner for an alert that is not in current data. Pinned web copy.")
  }
  static var noLongerFiringMessage: LocalizedStringResource {
    LocalizedStringResource("alertDetail.noLongerFiring.message",
                            defaultValue: "It may have resolved, or its fingerprint changed after an Alertmanager restart or rule edit.",
                            bundle: bundle, comment: "Explains why an alert may be missing from current data. Pinned web copy.")
  }
  /// Button that opens the Firing list.
  static var openFiring: LocalizedStringResource {
    LocalizedStringResource("alertDetail.openFiring", defaultValue: "Show firing alerts", bundle: bundle,
                            comment: "Button on an unknown alert that opens the list of firing alerts.")
  }
}

// MARK: Estate

extension MonitoringStrings {
  /// The accessibility label of the Inventory / Coverage / Findings picker.
  static var estateTabsLabel: LocalizedStringResource {
    LocalizedStringResource("estate.tabs.label", defaultValue: "Estate view", bundle: bundle,
                            comment: "Accessibility label of the Estate tab picker.")
  }
  /// One Estate tab title.
  static func estateTab(_ tab: EstateTab) -> LocalizedStringResource {
    switch tab {
    case .inventory:
      LocalizedStringResource("estate.tab.inventory", defaultValue: "Inventory", bundle: bundle,
                              comment: "Estate tab: declared hosts and services. Pinned web copy.")
    case .coverage:
      LocalizedStringResource("estate.tab.coverage", defaultValue: "Coverage", bundle: bundle,
                              comment: "Estate tab: monitoring coverage. Pinned web copy.")
    case .findings:
      LocalizedStringResource("estate.tab.findings", defaultValue: "Findings", bundle: bundle,
                              comment: "Estate tab: estate render findings. Pinned web copy.")
    }
  }
  /// Inventory search field prompt.
  static var inventorySearchPromptShort: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.searchPromptShort", defaultValue: "Search", bundle: bundle,
                            comment: "Placeholder of the Inventory search field at the largest text sizes, where the full prompt would be cut off.")
  }
  static var inventorySearchPrompt: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.searchPrompt", defaultValue: "Search hosts and services", bundle: bundle,
                            comment: "Placeholder of the Inventory search field.")
  }
  /// The search hides every host.
  static var inventoryFilteredEmpty: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.filteredEmpty", defaultValue: "No matching hosts or services",
                            bundle: bundle, comment: "Inventory title when the search matches nothing. Pinned web copy.")
  }
  /// Under the filtered-empty title.
  static var inventoryFilteredEmptyMessage: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.filteredEmpty.message",
                            defaultValue: "Clear the search to see every host and service.", bundle: bundle,
                            comment: "Inventory message when the search matches nothing.")
  }
  /// Button: empties the Inventory search.
  static var inventoryClearSearch: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.clearSearch", defaultValue: "Clear search", bundle: bundle,
                            comment: "Button label: clears the Inventory search.")
  }
  /// "N hosts" under a class header.
  static func inventoryHostCount(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("estate.inventory.hostCount %lld", defaultValue: "\(count) hosts", bundle: bundle,
                            comment: "Number of hosts in an Inventory class group.")
  }
  /// "N services" on a host row.
  static func inventoryServiceCount(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("estate.inventory.serviceCount %lld", defaultValue: "\(count) services", bundle: bundle,
                            comment: "Number of services declared on a host.")
  }
  /// Disclosure button: expand a host's services.
  static var inventoryShowServices: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.showServices", defaultValue: "Show services", bundle: bundle,
                            comment: "Button label: shows a host's services in the Inventory.")
  }
  /// Disclosure button: collapse a host's services.
  static var inventoryHideServices: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.hideServices", defaultValue: "Hide services", bundle: bundle,
                            comment: "Button label: hides a host's services in the Inventory.")
  }
  /// The live badge: "Live <status label>".
  static func inventoryLive(_ status: String) -> LocalizedStringResource {
    LocalizedStringResource("estate.inventory.liveStatus %@", defaultValue: "Live \(status)", bundle: bundle,
                            comment: "Live-health badge. The argument is a status label, such as Unknown. Pinned web copy.")
  }
  /// The note under a live badge whose live state is not current.
  static func inventoryLiveNote(_ staleness: CoverageStaleness) -> LocalizedStringResource {
    switch staleness {
    case .stale:
      LocalizedStringResource("estate.inventory.liveNote.stale", defaultValue: "Live state is stale", bundle: bundle,
                              comment: "Note beside a live badge whose live state is stale. Pinned web copy.")
    case .unavailable:
      LocalizedStringResource("estate.inventory.liveNote.unavailable", defaultValue: "Live state unavailable",
                              bundle: bundle, comment: "Note beside a live badge whose live state is unavailable.")
    case .notConfigured:
      LocalizedStringResource("estate.inventory.liveNote.notConfigured", defaultValue: "Live state not configured",
                              bundle: bundle, comment: "Note beside a live badge whose live state is not configured.")
    }
  }
  /// A coverage badge's text.
  static func inventoryCoverage(_ key: CoverageLabelKey) -> LocalizedStringResource {
    switch key {
    case .covered:
      LocalizedStringResource("estate.inventory.coverage.covered", defaultValue: "Covered", bundle: bundle,
                              comment: "Coverage badge: the entity is monitored. Pinned web copy.")
    case .gap:
      LocalizedStringResource("estate.inventory.coverage.gap", defaultValue: "Coverage gap", bundle: bundle,
                              comment: "Coverage badge: the entity is not monitored. Pinned web copy.")
    case .suppressed:
      LocalizedStringResource("estate.inventory.coverage.suppressed", defaultValue: "Suppressed", bundle: bundle,
                              comment: "Coverage badge: the entity is suppressed. Pinned web copy.")
    case .unknown:
      LocalizedStringResource("estate.inventory.coverage.unknown", defaultValue: "Coverage unknown", bundle: bundle,
                              comment: "Coverage badge: coverage is not known. Pinned web copy.")
    case .staleCoverage:
      LocalizedStringResource("estate.inventory.staleCoverage", defaultValue: "Stale coverage", bundle: bundle,
                              comment: "Coverage badge: covered, but the coverage data is stale. Pinned web copy.")
    case .noCoverage:
      LocalizedStringResource("estate.inventory.coverage.noCoverage", defaultValue: "No coverage", bundle: bundle,
                              comment: "Coverage badge: covered, but coverage data is unavailable. Pinned web copy.")
    case .coverageOff:
      LocalizedStringResource("estate.inventory.coverage.off", defaultValue: "Coverage off", bundle: bundle,
                              comment: "Coverage badge: covered, but coverage is not configured. Pinned web copy.")
    }
  }
  /// "Suppressed: <class> — <rationale>".
  static func inventorySuppression(_ suppressionClass: String, _ rationale: String) -> LocalizedStringResource {
    LocalizedStringResource("estate.inventory.suppression %1$@ %2$@",
                            defaultValue: "Suppressed: \(suppressionClass) — \(rationale)", bundle: bundle,
                            comment: "Suppression line on an Inventory row: the suppression class, then its rationale.")
  }
  /// The header of the host-less group of services whose host is not declared.
  static var inventoryOrphaned: LocalizedStringResource {
    LocalizedStringResource("estate.inventory.orphaned", defaultValue: "Orphaned services", bundle: bundle,
                            comment: "Inventory group of services whose host is not declared. Pinned web copy.")
  }
  /// Part marker source name: live target state.
  static var sourceLiveTargets: LocalizedStringResource {
    LocalizedStringResource("estate.source.liveTargets", defaultValue: "Live targets", bundle: bundle,
                            comment: "Data source name in a part marker: the live target state.")
  }
  /// Part marker source name: coverage.
  static var sourceCoverage: LocalizedStringResource {
    LocalizedStringResource("estate.source.coverage", defaultValue: "Coverage", bundle: bundle,
                            comment: "Data source name in a part marker: estate coverage.")
  }
  /// Part marker source name: findings.
  static var sourceFindings: LocalizedStringResource {
    LocalizedStringResource("estate.source.findings", defaultValue: "Findings", bundle: bundle,
                            comment: "Data source name in a part marker: estate findings.")
  }
  /// A collection class label; an unknown class reads "Generic host".
  static func collectionClass(_ value: OpenEnum<CollectionClass>) -> LocalizedStringResource {
    switch value.known {
    case .managedLinux:
      LocalizedStringResource("estate.class.managedLinux", defaultValue: "Managed Linux", bundle: bundle,
                              comment: "Collection class label. Pinned web copy.")
    case .hypervisorAPI:
      LocalizedStringResource("estate.class.hypervisorAPI", defaultValue: "Hypervisor API", bundle: bundle,
                              comment: "Collection class label. Pinned web copy.")
    case .nasAPI:
      LocalizedStringResource("estate.class.nasAPI", defaultValue: "NAS API", bundle: bundle,
                              comment: "Collection class label. Pinned web copy.")
    case .probeOnly:
      LocalizedStringResource("estate.class.probeOnly", defaultValue: "Probe-only", bundle: bundle,
                              comment: "Collection class label. Pinned web copy.")
    case .excluded:
      LocalizedStringResource("estate.class.excluded", defaultValue: "Excluded", bundle: bundle,
                              comment: "Collection class label. Pinned web copy.")
    case nil:
      LocalizedStringResource("estate.class.generic", defaultValue: "Generic host", bundle: bundle,
                              comment: "Collection class label for a class this app does not know.")
    }
  }
  /// The relationships picker's accessibility label.
  static var relationshipsLabel: LocalizedStringResource {
    LocalizedStringResource("estate.relationships.label", defaultValue: "Relationships", bundle: bundle,
                            comment: "Accessibility label of the Inventory relationships picker.")
  }
  /// One relationships list title.
  static func relationshipsList(_ list: RelationshipList) -> LocalizedStringResource {
    switch list {
    case .channels:
      LocalizedStringResource("estate.relationships.channels", defaultValue: "Channels", bundle: bundle,
                              comment: "Relationships list: notification channels. Pinned web copy.")
    case .routing:
      LocalizedStringResource("estate.relationships.routing", defaultValue: "Routing overrides", bundle: bundle,
                              comment: "Relationships list: severity routing overrides. Pinned web copy.")
    case .suppressions:
      LocalizedStringResource("estate.relationships.suppressions", defaultValue: "Suppressions", bundle: bundle,
                              comment: "Relationships list: suppression rules. Pinned web copy.")
    }
  }
  /// The empty text of one relationships list.
  static func relationshipsEmpty(_ list: RelationshipList) -> LocalizedStringResource {
    switch list {
    case .channels:
      LocalizedStringResource("estate.relationships.noChannels", defaultValue: "No channels declared", bundle: bundle,
                              comment: "Empty channels list. Pinned web copy.")
    case .routing:
      LocalizedStringResource("estate.relationships.noRouting", defaultValue: "No routing overrides declared",
                              bundle: bundle, comment: "Empty routing overrides list. Pinned web copy.")
    case .suppressions:
      LocalizedStringResource("estate.relationships.noSuppressions", defaultValue: "No suppressions declared",
                              bundle: bundle, comment: "Empty suppressions list. Pinned web copy.")
    }
  }
  /// Field label: a channel's kind.
  static var fieldKind: LocalizedStringResource {
    LocalizedStringResource("estate.field.kind", defaultValue: "Kind", bundle: bundle,
                            comment: "Label beside a technical identifier: the kind of a channel or entity.")
  }
  /// Field label: a channel's credential reference.
  static var fieldCredential: LocalizedStringResource {
    LocalizedStringResource("estate.field.credential", defaultValue: "Credential", bundle: bundle,
                            comment: "Label beside a credential reference (never the secret itself).")
  }
  /// Field label: where a declaration comes from.
  static var fieldSource: LocalizedStringResource {
    LocalizedStringResource("estate.field.source", defaultValue: "Source", bundle: bundle,
                            comment: "Label beside a source file and line reference.")
  }
  /// Field label: a routing override's severity.
  static var fieldSeverity: LocalizedStringResource {
    LocalizedStringResource("estate.field.severity", defaultValue: "Severity", bundle: bundle,
                            comment: "Label beside a raw alert severity.")
  }
  /// Field label: a routing override's channels.
  static var fieldChannels: LocalizedStringResource {
    LocalizedStringResource("estate.field.channels", defaultValue: "Channels", bundle: bundle,
                            comment: "Label beside a list of channel names.")
  }
  /// Field label: a suppression's target.
  static var fieldTarget: LocalizedStringResource {
    LocalizedStringResource("estate.field.target", defaultValue: "Target", bundle: bundle,
                            comment: "Label beside a suppression target name.")
  }
  /// Field label: a class (collection or suppression class).
  static var fieldClass: LocalizedStringResource {
    LocalizedStringResource("estate.field.class", defaultValue: "Class", bundle: bundle,
                            comment: "Label beside a collection or suppression class.")
  }
  /// Field label: a suppression's rationale.
  static var fieldRationale: LocalizedStringResource {
    LocalizedStringResource("estate.field.rationale", defaultValue: "Rationale", bundle: bundle,
                            comment: "Label beside a suppression rationale.")
  }
  /// Field label: monitoring artifacts.
  static var fieldArtifacts: LocalizedStringResource {
    LocalizedStringResource("estate.field.artifacts", defaultValue: "Artifacts", bundle: bundle,
                            comment: "Label beside a list of monitoring artifact names.")
  }
  /// Field label: the declared entity of a comparison row.
  static var fieldEntity: LocalizedStringResource {
    LocalizedStringResource("estate.field.entity", defaultValue: "Entity", bundle: bundle,
                            comment: "Label beside a declared entity identifier.")
  }
  /// Field label: a scrape target.
  static var fieldScrapeTarget: LocalizedStringResource {
    LocalizedStringResource("estate.field.scrapeTarget", defaultValue: "Scrape target", bundle: bundle,
                            comment: "Label beside a scrape target address.")
  }
  /// Field label: a scrape job.
  static var fieldJob: LocalizedStringResource {
    LocalizedStringResource("estate.field.scrapeJob", defaultValue: "Job", bundle: bundle,
                            comment: "Label beside a scrape job name.")
  }
  /// Field label: a scrape target's health.
  static var fieldScrapeHealth: LocalizedStringResource {
    LocalizedStringResource("estate.field.scrapeHealth", defaultValue: "Scrape health", bundle: bundle,
                            comment: "Label beside a scrape target's health status.")
  }
  /// Coverage heading: per-class totals.
  static var coverageClassTotals: LocalizedStringResource {
    LocalizedStringResource("estate.coverage.classTotals", defaultValue: "Class totals", bundle: bundle,
                            comment: "Coverage heading of the per-class totals. Pinned web copy.")
  }
  /// One coverage bucket's name.
  static func coverageBucket(_ bucket: CoverageBucket) -> LocalizedStringResource {
    switch bucket {
    case .covered:
      LocalizedStringResource("estate.coverage.covered", defaultValue: "Covered", bundle: bundle,
                              comment: "Coverage bucket and column: monitored entities. Pinned web copy.")
    case .gaps:
      LocalizedStringResource("estate.coverage.gaps", defaultValue: "Gaps", bundle: bundle,
                              comment: "Coverage bucket and column: unmonitored entities. Pinned web copy.")
    case .suppressed:
      LocalizedStringResource("estate.coverage.suppressed", defaultValue: "Suppressed", bundle: bundle,
                              comment: "Coverage bucket and column: suppressed entities. Pinned web copy.")
    }
  }
  /// Class totals column: the sum.
  static var coverageTotal: LocalizedStringResource {
    LocalizedStringResource("estate.coverage.total", defaultValue: "Total", bundle: bundle,
                            comment: "Class totals column: all entities of the class. Pinned web copy.")
  }
  /// A bucket title: "<bucket> (N)".
  static func coverageBucketTitle(_ bucket: String, _ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("estate.coverage.bucketTitle %1$@ %2$lld", defaultValue: "\(bucket) (\(count))",
                            bundle: bundle, comment: "Coverage bucket title: the bucket name, then its row count.")
  }
  /// VoiceOver text of one class totals row.
  static func coverageClassTotalA11y(_ name: String, _ covered: Int, _ gaps: Int, _ suppressed: Int,
                                     _ total: Int) -> LocalizedStringResource {
    LocalizedStringResource("estate.coverage.classTotal.a11y %1$@ %2$lld %3$lld %4$lld %5$lld",
                            defaultValue: "\(name): \(covered) covered, \(gaps) gaps, \(suppressed) suppressed, \(total) total",
                            bundle: bundle, comment: "VoiceOver label of a class totals row: the class, then counts.")
  }
  /// Declared-versus-scraped heading.
  static var coverageDeclaredVsScraped: LocalizedStringResource {
    LocalizedStringResource("estate.coverage.declaredVsScraped", defaultValue: "Declared vs scraped", bundle: bundle,
                            comment: "Coverage heading of the declared-versus-scraped comparison. Pinned web copy.")
  }
  /// One declared-versus-scraped outcome heading.
  static func coverageOutcome(_ outcome: DiffOutcome) -> LocalizedStringResource {
    switch outcome {
    case .missing:
      LocalizedStringResource("estate.coverage.missing", defaultValue: "Missing — declared, not scraped",
                              bundle: bundle, comment: "Comparison group heading. Pinned web copy.")
    case .unexpected:
      LocalizedStringResource("estate.coverage.unexpected", defaultValue: "Unexpected — scraped, not declared",
                              bundle: bundle, comment: "Comparison group heading. Pinned web copy.")
    case .matched:
      LocalizedStringResource("estate.coverage.outcome.matched", defaultValue: "Matched", bundle: bundle,
                              comment: "Comparison group heading: declared and scraped.")
    case .engine:
      LocalizedStringResource("estate.coverage.outcome.engine", defaultValue: "Engine", bundle: bundle,
                              comment: "Comparison group heading: the monitoring engine's own targets.")
    case .unknown:
      LocalizedStringResource("estate.coverage.outcome.unknown", defaultValue: "Unknown", bundle: bundle,
                              comment: "Comparison group heading: a state this app does not know.")
    }
  }
  /// The clean comparison state's title.
  static var coverageAgree: LocalizedStringResource {
    LocalizedStringResource("estate.coverage.agree", defaultValue: "Declared and scraped agree", bundle: bundle,
                            comment: "Comparison clean-state title. Pinned web copy.")
  }
  /// The clean comparison state's detail.
  static var coverageAgreeDetail: LocalizedStringResource {
    LocalizedStringResource("estate.coverage.agreeDetail", defaultValue: "No gaps or unexpected targets.",
                            bundle: bundle, comment: "Comparison clean-state detail. Pinned web copy.")
  }
  /// Part marker source name: the declared-versus-scraped comparison.
  static var sourceDeclaredVsScraped: LocalizedStringResource {
    LocalizedStringResource("estate.source.declaredVsScraped", defaultValue: "Declared vs scraped", bundle: bundle,
                            comment: "Data source name in a part marker: the declared-versus-scraped comparison.")
  }
  /// "Filter (N)" on the Findings tab.
  static func findingsFilter(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("estate.findings.filter %lld", defaultValue: "Filter (\(count))", bundle: bundle,
                            comment: "Button label: opens the Findings filter; the count of active filters.")
  }
  /// Button: clears the Findings filter.
  static var findingsClear: LocalizedStringResource {
    LocalizedStringResource("estate.findings.clearFilter", defaultValue: "Clear", bundle: bundle,
                            comment: "Button label: clears the Findings filter.")
  }
  /// The Findings filter sheet's title.
  static var findingsSheetTitle: LocalizedStringResource {
    LocalizedStringResource("estate.findings.sheetTitle", defaultValue: "Filter findings", bundle: bundle,
                            comment: "Title of the Findings filter sheet.")
  }
  /// Filter sheet section: severities.
  static var findingsSeverity: LocalizedStringResource {
    LocalizedStringResource("estate.findings.severityHeader", defaultValue: "Severity", bundle: bundle,
                            comment: "Findings filter section header: finding severities.")
  }
  /// Filter sheet section: finding codes.
  static var findingsCode: LocalizedStringResource {
    LocalizedStringResource("estate.findings.codeHeader", defaultValue: "Code", bundle: bundle,
                            comment: "Findings filter section header: finding codes.")
  }
  /// One finding severity's label.
  static func findingSeverity(_ severity: FindingSeverity) -> LocalizedStringResource {
    switch severity {
    case .error:
      LocalizedStringResource("estate.findings.severityError", defaultValue: "Error", bundle: bundle,
                              comment: "Finding severity label. Pinned web copy.")
    case .warning:
      LocalizedStringResource("estate.findings.severityWarning", defaultValue: "Warning", bundle: bundle,
                              comment: "Finding severity label. Pinned web copy.")
    case .info:
      LocalizedStringResource("estate.findings.severityInfo", defaultValue: "Info", bundle: bundle,
                              comment: "Finding severity label. Pinned web copy.")
    }
  }
  /// The filter hides every finding.
  static var findingsFilteredEmpty: LocalizedStringResource {
    LocalizedStringResource("estate.findings.filteredEmpty", defaultValue: "No findings match the current filter",
                            bundle: bundle, comment: "Findings title when the filter matches nothing. Pinned web copy.")
  }
  /// Under the filtered-empty title.
  static var findingsFilteredEmptyMessage: LocalizedStringResource {
    LocalizedStringResource("estate.findings.filteredEmpty.message", defaultValue: "Clear the filters to see every finding.",
                            bundle: bundle, comment: "Findings message when the filter matches nothing.")
  }
  /// An unavailable findings part whose retained value is empty.
  static var findingsLastRenderEmpty: LocalizedStringResource {
    LocalizedStringResource("estate.findings.lastRenderEmpty", defaultValue: "No findings in the last available render",
                            bundle: bundle, comment: "Findings text when only an older, empty render is available. Pinned web copy.")
  }
  /// "Fix: <text>" under a finding.
  static func findingsFix(_ fix: String) -> LocalizedStringResource {
    LocalizedStringResource("estate.findings.fixText %@", defaultValue: "Fix: \(fix)", bundle: bundle,
                            comment: "The suggested fix of a finding. The argument is server text.")
  }
}

// MARK: Timeline

extension MonitoringStrings {
  /// The toolbar's live state while live.
  static var timelineLive: LocalizedStringResource {
    LocalizedStringResource("timeline.liveLabel", defaultValue: "Live", bundle: bundle,
                            comment: "Timeline live-state label while following now. Pinned web copy.")
  }
  /// The toolbar's live state while paused.
  static func timelineShowingUntil(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.showingUntil %@", defaultValue: "Showing until \(time)", bundle: bundle,
                            comment: "Timeline live-state label while paused. The argument is an estate time. Pinned web copy.")
  }
  /// The live-state element's spoken value while live.
  static var timelineStateValueLive: LocalizedStringResource {
    LocalizedStringResource("timeline.liveState.valueLive", defaultValue: "live", bundle: bundle,
                            comment: "VoiceOver value of the Timeline live-state label while live.")
  }
  /// The live-state element's spoken value while paused.
  static var timelineStateValuePaused: LocalizedStringResource {
    LocalizedStringResource("timeline.liveState.valuePaused", defaultValue: "paused", bundle: bundle,
                            comment: "VoiceOver value of the Timeline live-state label while paused.")
  }
  /// The pause button while live.
  static var timelinePause: LocalizedStringResource {
    LocalizedStringResource("timeline.pause", defaultValue: "Pause", bundle: bundle,
                            comment: "Timeline button that freezes the window. Pinned web copy.")
  }
  /// The pause button while paused.
  static var timelineResume: LocalizedStringResource {
    LocalizedStringResource("timeline.resume", defaultValue: "Paused — resume live", bundle: bundle,
                            comment: "Timeline button that resumes following now. Pinned web copy.")
  }
  /// Announced when the Timeline pauses.
  static var timelinePausedAnnouncement: LocalizedStringResource {
    LocalizedStringResource("timeline.paused.announce", defaultValue: "Live updates paused", bundle: bundle,
                            comment: "VoiceOver announcement when the Timeline pauses. Pinned web copy.")
  }
  /// Announced when the Timeline resumes.
  static var timelineResumedAnnouncement: LocalizedStringResource {
    LocalizedStringResource("timeline.resumed.announce", defaultValue: "Live updates resumed", bundle: bundle,
                            comment: "VoiceOver announcement when the Timeline resumes live.")
  }
  /// "Times in <zone>".
  static func timelineTimesIn(_ zone: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.timesIn %@", defaultValue: "Times in \(zone)", bundle: bundle,
                            comment: "Timeline note naming the estate time zone. Pinned web copy.")
  }
  /// The Timeline range picker's label.
  static var timelineRangeLabel: LocalizedStringResource {
    LocalizedStringResource("timeline.range.label", defaultValue: "Time range", bundle: bundle,
                            comment: "Label of the Timeline range picker.")
  }
  /// "Domains (N)".
  static func timelineDomains(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("timeline.domains %lld", defaultValue: "Domains (\(count))", bundle: bundle,
                            comment: "Timeline group header for DNS-domain check lanes. The argument is the count.")
  }
  /// The partial-evidence note on a lane.
  static var timelinePartialEvidence: LocalizedStringResource {
    LocalizedStringResource("timeline.partialEvidence", defaultValue: "partial evidence", bundle: bundle,
                            comment: "Note on a timeline lane drawn from incomplete evidence. Pinned web copy.")
  }
  /// Why a lane's evidence is partial.
  static func timelinePartial(_ reason: PartialReason, since: String?) -> LocalizedStringResource {
    switch reason {
    case .notLoaded:
      LocalizedStringResource("timeline.partial.notLoaded", defaultValue: "not loaded", bundle: bundle,
                              comment: "Partial-evidence reason: check history not loaded. Pinned web copy.")
    case .loading:
      LocalizedStringResource("timeline.partial.loading", defaultValue: "loading", bundle: bundle,
                              comment: "Partial-evidence reason: check history loading. Pinned web copy.")
    case .evidenceUnavailable:
      LocalizedStringResource("timeline.partial.evidenceUnavailable", defaultValue: "evidence unavailable",
                              bundle: bundle, comment: "Partial-evidence reason: check history failed. Pinned web copy.")
    case .coverageLimited:
      timelineCoverageLimited(since ?? EstateClock.unparseable)
    }
  }
  /// "check history covers only since <time>".
  static func timelineCoverageLimited(_ since: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.partial.coverageLimited %@",
                            defaultValue: "check history covers only since \(since)", bundle: bundle,
                            comment: "Partial-evidence reason. The argument is an estate time. Pinned web copy.")
  }
  /// A lane segment with no evidence.
  static var timelineNoData: LocalizedStringResource {
    LocalizedStringResource("timeline.noData", defaultValue: "no data", bundle: bundle,
                            comment: "A timeline time span with no evidence. Pinned web copy.")
  }
  /// A service whose checks have no history.
  static var timelineCheckHistoryUnavailable: LocalizedStringResource {
    LocalizedStringResource("timeline.checkHistoryUnavailable", defaultValue: "check history not available",
                            bundle: bundle, comment: "Note on a service lane whose checks keep no history. Pinned web copy.")
  }
  /// A lane whose target does not keep the selected range.
  static var timelineRangeNotAvailable: LocalizedStringResource {
    LocalizedStringResource("timeline.rangeNotAvailable", defaultValue: "Not available at this range", bundle: bundle,
                            comment: "Shown instead of a lane plot when the target does not keep the selected range.")
  }
  /// The swimlane heading.
  static var timelineAlertHistory: LocalizedStringResource {
    LocalizedStringResource("timeline.alertHistory", defaultValue: "Alert history", bundle: bundle,
                            comment: "Heading of the Timeline alert-history swimlane.")
  }
  /// A swimlane row's heading.
  static func swimRow(_ severity: SeverityKey) -> LocalizedStringResource {
    switch severity {
    case .critical:
      LocalizedStringResource("timeline.swim.critical", defaultValue: "Critical", bundle: bundle,
                              comment: "Swimlane row heading. Pinned web copy.")
    case .warning:
      LocalizedStringResource("timeline.swim.warning", defaultValue: "Warning", bundle: bundle,
                              comment: "Swimlane row heading. Pinned web copy.")
    case .info:
      LocalizedStringResource("timeline.swim.infoRow", defaultValue: "Info", bundle: bundle,
                              comment: "Swimlane row heading. Pinned web copy.")
    case .unknown:
      LocalizedStringResource("timeline.swim.unknown", defaultValue: "Unknown severity", bundle: bundle,
                              comment: "Swimlane row heading for severities outside the contract. Pinned web copy.")
    }
  }
  /// "+k overlapping" at the end of the last sub-lane.
  static func swimOverlapping(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("timeline.swim.overlapping %lld", defaultValue: "+\(count) overlapping", bundle: bundle,
                            comment: "Swimlane badge: intervals not drawn because the sub-lanes are full. Pinned web copy.")
  }
  /// The legend entry for unmatched intervals.
  static var swimUnmatched: LocalizedStringResource {
    LocalizedStringResource("timeline.swim.unmatched", defaultValue: "unmatched target", bundle: bundle,
                            comment: "Swimlane legend: an interval whose target is not in the estate. Pinned web copy.")
  }
  /// A swimlane row with nothing in the window.
  static var swimNoneInWindow: LocalizedStringResource {
    LocalizedStringResource("timeline.swim.noneInWindow", defaultValue: "No alerts in the window", bundle: bundle,
                            comment: "VoiceOver value of a swimlane row with no intervals in the window.")
  }
  /// "<row heading>, <status>" for a swimlane row.
  static func swimRowLabel(_ row: String, _ status: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.swim.rowLabel %1$@ %2$@", defaultValue: "\(row), \(status)", bundle: bundle,
                            comment: "VoiceOver label of a swimlane row. Arguments: row heading, status label.")
  }
  /// "<alertname> — <target> — <start> → <end>".
  static func swimInterval(_ alertname: String, _ target: String, _ start: String,
                           _ end: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.swim.interval %1$@ %2$@ %3$@ %4$@",
                            defaultValue: "\(alertname) — \(target) — \(start) → \(end)", bundle: bundle,
                            comment: "A swimlane interval. Arguments: alert name, target, start and end times. Pinned web copy.")
  }
  /// "No problems in the last <range>".
  static func laneNoProblems(_ range: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.noProblems %@", defaultValue: "No problems in the last \(range)",
                            bundle: bundle, comment: "VoiceOver value of a healthy lane. The argument is a spoken range.")
  }
  /// The lane VoiceOver hint for lanes that do not open anything.
  static var laneAdjustHint: LocalizedStringResource {
    LocalizedStringResource("timeline.lane.adjustHint", defaultValue: "Swipe up or down to step through the lane",
                            bundle: bundle, comment: "VoiceOver hint on a timeline lane.")
  }
  /// "<name>, <status>".
  static func laneLabel(_ name: String, _ status: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.label %1$@ %2$@", defaultValue: "\(name), \(status)", bundle: bundle,
                            comment: "VoiceOver label of a lane. Arguments: lane name, status label.")
  }
  /// "<name>, <status>, partial evidence".
  static func laneLabelPartial(_ name: String, _ status: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.labelPartial %1$@ %2$@", defaultValue: "\(name), \(status), partial evidence",
                            bundle: bundle, comment: "VoiceOver label of a lane with partial evidence. Arguments: name, status.")
  }
  /// One problem interval in a lane summary: "<status> <start> to <end>".
  static func laneInterval(_ status: String, _ start: String, _ end: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.interval %1$@ %2$@ %3$@", defaultValue: "\(status) \(start) to \(end)",
                            bundle: bundle, comment: "One problem interval in a lane's VoiceOver value. Arguments: status, start, end.")
  }
  /// "and N more" after the listed intervals.
  static func laneAndMore(_ count: Int) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.andMore %lld", defaultValue: "and \(count) more", bundle: bundle,
                            comment: "Ends a lane summary that lists only the first intervals. The argument is the rest.")
  }
  /// One adjustable step: "<status> from <start> to <end>".
  static func laneStep(_ status: String, _ start: String, _ end: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.step %1$@ %2$@ %3$@", defaultValue: "\(status) from \(start) to \(end)",
                            bundle: bundle, comment: "VoiceOver value of one lane segment. Arguments: status, start, end.")
  }
  /// One adjustable step with alerts: "<status> from <start> to <end>: <names>".
  static func laneStepNames(_ status: String, _ start: String, _ end: String,
                            _ names: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.stepNames %1$@ %2$@ %3$@ %4$@",
                            defaultValue: "\(status) from \(start) to \(end): \(names)", bundle: bundle,
                            comment: "VoiceOver value of one lane segment. Arguments: status, start, end, alert names.")
  }
  /// The scrub readout: "<status> at <time>".
  static func laneReadout(_ status: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.readout %1$@ %2$@", defaultValue: "\(status) at \(time)", bundle: bundle,
                            comment: "Lane scrub readout. Arguments: status, estate time.")
  }
  /// The scrub readout with alerts: "<status>: <names> at <time>".
  static func laneReadoutNames(_ status: String, _ names: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("timeline.lane.readoutNames %1$@ %2$@ %3$@", defaultValue: "\(status): \(names) at \(time)",
                            bundle: bundle, comment: "Lane scrub readout. Arguments: status, alert names, estate time.")
  }
}

// MARK: Target detail

extension MonitoringStrings {
  /// A target detail section header.
  static func targetDetailSection(_ section: TargetDetailSection) -> LocalizedStringResource {
    switch section {
    case .status:
      LocalizedStringResource("targetDetail.section.status", defaultValue: "Status", bundle: bundle,
                              comment: "Target detail section header.")
    case .signals:
      LocalizedStringResource("targetDetail.section.signals", defaultValue: "Live signals", bundle: bundle,
                              comment: "Target detail section header. Pinned web copy.")
    case .alerts:
      LocalizedStringResource("targetDetail.section.alerts", defaultValue: "Firing alerts", bundle: bundle,
                              comment: "Target detail section header. Pinned web copy.")
    case .checks:
      LocalizedStringResource("targetDetail.section.checks", defaultValue: "Recent checks", bundle: bundle,
                              comment: "Target detail section header. Pinned web copy.")
    case .facts:
      LocalizedStringResource("targetDetail.section.facts", defaultValue: "Declared facts", bundle: bundle,
                              comment: "Target detail section header. Pinned web copy.")
    case .artifacts:
      LocalizedStringResource("targetDetail.section.artifacts", defaultValue: "Monitoring artifacts", bundle: bundle,
                              comment: "Target detail section header. Pinned web copy.")
    case .services:
      LocalizedStringResource("targetDetail.section.services", defaultValue: "Services", bundle: bundle,
                              comment: "Target detail section header: a host's services. Pinned web copy.")
    case .charts:
      LocalizedStringResource("targetDetail.section.charts", defaultValue: "History", bundle: bundle,
                              comment: "Target detail section header for the history charts.")
    case .links:
      LocalizedStringResource("targetDetail.section.links", defaultValue: "Links", bundle: bundle,
                              comment: "Target detail section header for external links.")
    }
  }
  /// A section header for last-seen content: "<header> (last seen)".
  static func targetDetailLastSeenHeader(_ header: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.lastSeenHeader %@", defaultValue: "\(header) (last seen)", bundle: bundle,
                            comment: "Section header for content remembered from earlier data. The argument is the header.")
  }
  static var targetDetailTitleFallback: LocalizedStringResource {
    LocalizedStringResource("targetDetail.titleFallback", defaultValue: "Target", bundle: bundle,
                            comment: "Navigation title of target detail before its name is known.")
  }
  static var targetNotInEstate: LocalizedStringResource {
    LocalizedStringResource("targetDetail.notInEstate", defaultValue: "Not in the current estate", bundle: bundle,
                            comment: "Status shown for a target missing from current data. Pinned web copy.")
  }
  static var targetNotInEstateDetail: LocalizedStringResource {
    LocalizedStringResource("targetDetail.notInEstate.detail",
                            defaultValue: "This target is not present in the current estate. It may have been removed, renamed, or never declared.",
                            bundle: bundle, comment: "Explains why a target is shown as not in the current estate.")
  }
  static var targetShowEstate: LocalizedStringResource {
    LocalizedStringResource("targetDetail.showEstate", defaultValue: "Show Estate", bundle: bundle,
                            comment: "Button: returns to the Estate list from an unknown target.")
  }
  static var targetShowInAlerts: LocalizedStringResource {
    LocalizedStringResource("targetDetail.showInAlerts", defaultValue: "Show in Alerts", bundle: bundle,
                            comment: "Button: opens the Firing list filtered to this target.")
  }
  static var targetSuppression: LocalizedStringResource {
    LocalizedStringResource("targetDetail.fact.suppression", defaultValue: "Suppression", bundle: bundle,
                            comment: "Label beside a target's suppression class and rationale. Pinned web copy.")
  }
  static var targetNotSuppressed: LocalizedStringResource {
    LocalizedStringResource("targetDetail.notSuppressed", defaultValue: "Not suppressed", bundle: bundle,
                            comment: "Suppression value for a target that is not suppressed. Pinned web copy.")
  }
  /// "<class> — <rationale>".
  static func targetSuppressionValue(_ suppressionClass: String, _ rationale: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.suppressionValue %1$@ %2$@", defaultValue: "\(suppressionClass) — \(rationale)",
                            bundle: bundle, comment: "Suppression value. Arguments: suppression class, rationale.")
  }
  static var targetLiveLabel: LocalizedStringResource {
    LocalizedStringResource("targetDetail.liveLabel", defaultValue: "Live", bundle: bundle,
                            comment: "Label beside a target's liveness status.")
  }
  static var targetStatusLabel: LocalizedStringResource {
    LocalizedStringResource("targetDetail.statusLabel", defaultValue: "Status", bundle: bundle,
                            comment: "Label beside a target's status.")
  }
  static var targetEvidence: LocalizedStringResource {
    LocalizedStringResource("targetDetail.evidence", defaultValue: "Status evidence", bundle: bundle,
                            comment: "Source name of a target's status evidence, used in a not-current marker.")
  }
  static var targetRemembered: LocalizedStringResource {
    LocalizedStringResource("targetDetail.remembered", defaultValue: "Remembered data", bundle: bundle,
                            comment: "Source name of a last-seen section, used in its unavailable marker.")
  }
  /// "Started <time> (<relative>)".
  static func targetStarted(_ time: String, _ relative: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.started %1$@ %2$@", defaultValue: "Started \(time) (\(relative))",
                            bundle: bundle, comment: "When an alert started. Arguments: estate time, relative age. Pinned web copy.")
  }
  static var targetStartTimeUnavailable: LocalizedStringResource {
    LocalizedStringResource("targetDetail.startTimeUnavailable", defaultValue: "Start time unavailable", bundle: bundle,
                            comment: "Shown when an alert start time cannot be read. Pinned web copy.")
  }
  static var targetCheckSucceeded: LocalizedStringResource {
    LocalizedStringResource("targetDetail.check.succeeded", defaultValue: "Succeeded", bundle: bundle,
                            comment: "Result of a passing check. Pinned web copy.")
  }
  static var targetCheckFailed: LocalizedStringResource {
    LocalizedStringResource("targetDetail.check.failed", defaultValue: "Failed", bundle: bundle,
                            comment: "Result of a failing check. Pinned web copy.")
  }
  static var targetCheckUnavailable: LocalizedStringResource {
    LocalizedStringResource("targetDetail.check.unavailable", defaultValue: "Result unavailable", bundle: bundle,
                            comment: "Result of a check with no result yet. Pinned web copy.")
  }
  static var targetCheckTimeUnavailable: LocalizedStringResource {
    LocalizedStringResource("targetDetail.check.timeUnavailable", defaultValue: "Observation time unavailable",
                            bundle: bundle, comment: "Shown when a check observation time cannot be read. Pinned web copy.")
  }
  /// "<n> ms".
  static func targetCheckDuration(_ milliseconds: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.check.duration %@", defaultValue: "\(milliseconds) ms", bundle: bundle,
                            comment: "A check's response time. The argument is a number of milliseconds.")
  }
  static var targetCheckNoDuration: LocalizedStringResource {
    LocalizedStringResource("targetDetail.check.noDuration", defaultValue: "no duration", bundle: bundle,
                            comment: "VoiceOver text for a check without a response time.")
  }
  static var targetNoneDeclared: LocalizedStringResource {
    LocalizedStringResource("targetDetail.noneDeclared", defaultValue: "None declared.", bundle: bundle,
                            comment: "An empty declared list. Pinned web copy.")
  }
  static var targetScrapeTargets: LocalizedStringResource {
    LocalizedStringResource("targetDetail.artifacts.scrapeTargets", defaultValue: "Scrape targets", bundle: bundle,
                            comment: "Sub-header for a host's declared scrape targets. Pinned web copy.")
  }
  static var targetGatusEndpoints: LocalizedStringResource {
    LocalizedStringResource("targetDetail.artifacts.gatusEndpoints", defaultValue: "Gatus endpoints", bundle: bundle,
                            comment: "Sub-header for a service's Gatus endpoints. Pinned web copy.")
  }
  static var targetEndpointAlerts: LocalizedStringResource {
    LocalizedStringResource("targetDetail.artifacts.endpointAlerts", defaultValue: "Declared endpoint alerts",
                            bundle: bundle, comment: "Sub-header for a service's endpoint alert bindings. Pinned web copy.")
  }
  static var targetRenderedArtifacts: LocalizedStringResource {
    LocalizedStringResource("targetDetail.artifacts.rendered", defaultValue: "Rendered artifacts", bundle: bundle,
                            comment: "Sub-header for rendered monitoring artifacts. Pinned web copy.")
  }
  /// "<job> — <instance>".
  static func targetScrapeTarget(_ job: String, _ instance: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.scrapeTarget %1$@ %2$@", defaultValue: "\(job) — \(instance)", bundle: bundle,
                            comment: "One declared scrape target. Arguments: job, instance.")
  }
  /// A scrape health label.
  static func targetScrapeHealth(_ label: ScrapeHealthLabel) -> LocalizedStringResource {
    switch label {
    case .up:
      LocalizedStringResource("targetDetail.scrape.up", defaultValue: "Up", bundle: bundle,
                              comment: "Scrape health of a scraped target. Pinned web copy.")
    case .down:
      LocalizedStringResource("targetDetail.scrape.down", defaultValue: "Down", bundle: bundle,
                              comment: "Scrape health of a target whose scrape fails. Pinned web copy.")
    case .notDiscovered:
      LocalizedStringResource("targetDetail.scrape.notDiscovered", defaultValue: "Not discovered", bundle: bundle,
                              comment: "Scrape health of a declared target the engine has not discovered. Pinned web copy.")
    case .unknown:
      LocalizedStringResource("targetDetail.scrape.unknown", defaultValue: "Unknown", bundle: bundle,
                              comment: "Scrape health that cannot be determined. Pinned web copy.")
    }
  }
  /// "<description> (disabled)".
  static func targetEndpointAlertDisabledText(_ text: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.endpointAlert.disabledText %@", defaultValue: "\(text) (disabled)",
                            bundle: bundle, comment: "A disabled endpoint alert binding. The argument is its description.")
  }
  static var targetFactCanonicalID: LocalizedStringResource {
    LocalizedStringResource("targetDetail.fact.canonicalId", defaultValue: "Canonical id", bundle: bundle,
                            comment: "Label beside a target's canonical id. Pinned web copy.")
  }
  static var targetFactDeclaredAt: LocalizedStringResource {
    LocalizedStringResource("targetDetail.fact.declaredAt", defaultValue: "Declared at", bundle: bundle,
                            comment: "Label beside the file and line that declares a target. Pinned web copy.")
  }
  static var targetFactOwningHost: LocalizedStringResource {
    LocalizedStringResource("targetDetail.fact.owningHost", defaultValue: "Owning host", bundle: bundle,
                            comment: "Label beside a service's host. Pinned web copy.")
  }
  static var targetGenericHost: LocalizedStringResource {
    LocalizedStringResource("targetDetail.genericHost", defaultValue: "Generic host", bundle: bundle,
                            comment: "Collection class shown for a class this app does not know.")
  }
  /// The label of one declared fact term.
  static func targetFactTerm(_ term: DeclaredTerm) -> LocalizedStringResource {
    switch term {
    case .host:
      LocalizedStringResource("targetDetail.fact.host", defaultValue: "Host", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .collectionClass:
      LocalizedStringResource("targetDetail.fact.collectionClass", defaultValue: "Collection class", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .addresses:
      LocalizedStringResource("targetDetail.fact.addresses", defaultValue: "Addresses", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .service:
      LocalizedStringResource("targetDetail.fact.service", defaultValue: "Service", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .kind:
      LocalizedStringResource("targetDetail.fact.kind", defaultValue: "Kind", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .exporterPorts:
      LocalizedStringResource("targetDetail.fact.exporterPorts", defaultValue: "Exporter ports", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .cadvisor:
      LocalizedStringResource("targetDetail.fact.cadvisor", defaultValue: "cAdvisor", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .heartbeat:
      LocalizedStringResource("targetDetail.fact.heartbeat", defaultValue: "Heartbeat", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .deliveryForm:
      LocalizedStringResource("targetDetail.fact.deliveryForm", defaultValue: "Delivery form", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .commandSignals:
      LocalizedStringResource("targetDetail.fact.commandSignals", defaultValue: "Command signals", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .apiEndpoint:
      LocalizedStringResource("targetDetail.fact.apiEndpoint", defaultValue: "API endpoint", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .credential:
      LocalizedStringResource("targetDetail.fact.credential", defaultValue: "Credential", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .api:
      LocalizedStringResource("targetDetail.fact.api", defaultValue: "API", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .probeKind:
      LocalizedStringResource("targetDetail.fact.probeKind", defaultValue: "Probe kind", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .probeTarget:
      LocalizedStringResource("targetDetail.fact.probeTarget", defaultValue: "Probe target", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .probeExpects:
      LocalizedStringResource("targetDetail.fact.probeExpects", defaultValue: "Probe expects", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .managed:
      LocalizedStringResource("targetDetail.fact.managed", defaultValue: "Managed", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .deepHealth:
      LocalizedStringResource("targetDetail.fact.deepHealth", defaultValue: "Deep health", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .ingress:
      LocalizedStringResource("targetDetail.fact.ingress", defaultValue: "Ingress", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .healthEndpoint:
      LocalizedStringResource("targetDetail.fact.healthEndpoint", defaultValue: "Health endpoint", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .healthMetrics:
      LocalizedStringResource("targetDetail.fact.healthMetrics", defaultValue: "Health metrics", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .healthCredential:
      LocalizedStringResource("targetDetail.fact.healthCredential", defaultValue: "Health credential", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    case .backupFreshness:
      LocalizedStringResource("targetDetail.fact.backupFreshness", defaultValue: "Backup freshness", bundle: bundle,
                              comment: "Declared fact label. Pinned web copy.")
    }
  }
  static var targetFactNone: LocalizedStringResource {
    LocalizedStringResource("targetDetail.value.none", defaultValue: "none", bundle: bundle,
                            comment: "Declared fact value: nothing declared. Pinned web copy.")
  }
  static var targetFactNotConfigured: LocalizedStringResource {
    LocalizedStringResource("targetDetail.value.notConfigured", defaultValue: "not configured", bundle: bundle,
                            comment: "Declared fact value: the API is not configured. Pinned web copy.")
  }
  static var targetFactNotDeclared: LocalizedStringResource {
    LocalizedStringResource("targetDetail.value.notDeclared", defaultValue: "not declared", bundle: bundle,
                            comment: "Declared fact value: backup freshness is not declared. Pinned web copy.")
  }
  /// "<signal> within <threshold> (checked every <interval><suffix>)".
  static func targetBackupFreshness(_ signal: String, _ threshold: String, _ interval: String,
                                    _ suffix: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.backupFreshness %1$@ %2$@ %3$@ %4$@",
                            defaultValue: "\(signal) within \(threshold) (checked every \(interval)\(suffix))",
                            bundle: bundle,
                            comment: "Backup freshness value. Arguments: signal, threshold, interval, an optional delivery-command suffix. Pinned web copy.")
  }
  static var targetBackupWithCommand: LocalizedStringResource {
    LocalizedStringResource("targetDetail.backupFreshness.withCommand", defaultValue: ", with delivery command",
                            bundle: bundle, comment: "Suffix of the backup freshness value when a delivery command is declared. Pinned web copy.")
  }
  /// "<name> every <interval> — <command>".
  static func targetCommandSignal(_ name: String, _ interval: String, _ command: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.commandSignal %1$@ %2$@ %3$@", defaultValue: "\(name) every \(interval) — \(command)",
                            bundle: bundle, comment: "One declared command signal. Arguments: name, interval, command. Pinned web copy.")
  }
  /// " (credential <display>)".
  static func targetCommandCredential(_ display: String) -> LocalizedStringResource {
    LocalizedStringResource("targetDetail.commandSignal.credential %@", defaultValue: " (credential \(display))",
                            bundle: bundle, comment: "Suffix naming a command signal's credential display text. Pinned web copy.")
  }
  /// An external link's label.
  static func targetLinkLabel(_ kind: ExternalLink.Kind) -> LocalizedStringResource {
    switch kind {
    case .grafana:
      LocalizedStringResource("targetDetail.link.grafana", defaultValue: "Grafana dashboard", bundle: bundle,
                              comment: "Button that opens the target's Grafana dashboard in the browser.")
    case .ingress:
      LocalizedStringResource("targetDetail.link.ingress", defaultValue: "Ingress", bundle: bundle,
                              comment: "Button that opens the service's ingress address in the browser.")
    }
  }
  static var targetLinkUnavailable: LocalizedStringResource {
    LocalizedStringResource("targetDetail.linkUnavailable", defaultValue: "Link unavailable", bundle: bundle,
                            comment: "Shown instead of a link whose address cannot be opened safely.")
  }
  static var targetOpensInBrowser: LocalizedStringResource {
    LocalizedStringResource("targetDetail.opensInBrowser", defaultValue: "Opens in the browser", bundle: bundle,
                            comment: "VoiceOver hint for an external link button.")
  }
}
