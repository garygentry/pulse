import Foundation

/// StatusUI display strings: the labels of the web-pinned status tables. Each member is a direct initialiser call
/// with literal `key`, `defaultValue` and `comment`, so Xcode's string extraction fills `Localizable.xcstrings`.
enum StatusUIStrings {
  static var targetOK: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.ok", defaultValue: "OK",
                            bundle: StatusUIResources.strings,
                            comment: "Target status ok. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetWarning: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.warning", defaultValue: "Warning",
                            bundle: StatusUIResources.strings,
                            comment: "Target status warning. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetCritical: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.critical", defaultValue: "Critical",
                            bundle: StatusUIResources.strings,
                            comment: "Target status critical. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetUnknown: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.unknown", defaultValue: "Unknown",
                            bundle: StatusUIResources.strings,
                            comment: "Target status unknown. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetSuppressed: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.suppressed", defaultValue: "Suppressed",
                            bundle: StatusUIResources.strings,
                            comment: "Target status suppressed. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var severityCritical: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.critical", defaultValue: "Critical",
                            bundle: StatusUIResources.strings,
                            comment: "Alert severity critical. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityWarning: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.warning", defaultValue: "Warning",
                            bundle: StatusUIResources.strings,
                            comment: "Alert severity warning. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityInfo: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.info", defaultValue: "Info",
                            bundle: StatusUIResources.strings,
                            comment: "Alert severity info. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityUnknown: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.unknown", defaultValue: "Unknown",
                            bundle: StatusUIResources.strings,
                            comment: "Unrecognised alert severity. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var alertSuppressed: LocalizedStringResource {
    LocalizedStringResource("status.alertState.suppressed", defaultValue: "Suppressed",
                            bundle: StatusUIResources.strings,
                            comment: "Alert state: silenced or inhibited. Must equal the web ALERT_STATE label (pinned).")
  }
  static var intervalFailed: LocalizedStringResource {
    LocalizedStringResource("status.alertInterval.failed", defaultValue: "Failed",
                            bundle: StatusUIResources.strings,
                            comment: "History interval that failed to evaluate. Must equal the web ALERT_INTERVAL label (pinned).")
  }
  static var availabilityCurrent: LocalizedStringResource {
    LocalizedStringResource("status.availability.current", defaultValue: "Current",
                            bundle: StatusUIResources.strings,
                            comment: "Part marker: the data source is current. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var availabilityStale: LocalizedStringResource {
    LocalizedStringResource("status.availability.stale", defaultValue: "Stale",
                            bundle: StatusUIResources.strings,
                            comment: "Part marker: the data source is stale. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var availabilityUnavailable: LocalizedStringResource {
    LocalizedStringResource("status.availability.unavailable", defaultValue: "Unavailable",
                            bundle: StatusUIResources.strings,
                            comment: "Part marker: the data source is unavailable. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var availabilityNotConfigured: LocalizedStringResource {
    LocalizedStringResource("status.availability.notConfigured", defaultValue: "Not configured",
                            bundle: StatusUIResources.strings,
                            comment: "Part marker: the data source is not configured. Must equal the web AVAILABILITY_LABEL (pinned).")
  }
  static var silenceActive: LocalizedStringResource {
    LocalizedStringResource("status.silence.active", defaultValue: "Active",
                            bundle: StatusUIResources.strings,
                            comment: "Silence state: the silence is in effect.")
  }
  static var silencePending: LocalizedStringResource {
    LocalizedStringResource("status.silence.pending", defaultValue: "Pending",
                            bundle: StatusUIResources.strings,
                            comment: "Silence state: the silence starts in the future.")
  }
  static var silenceExpired: LocalizedStringResource {
    LocalizedStringResource("status.silence.expired", defaultValue: "Expired",
                            bundle: StatusUIResources.strings,
                            comment: "Silence state: the silence has ended.")
  }
}
