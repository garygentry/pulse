import Foundation

/// AppShell's resource bundle, for code and for tests (`@testable import AppShell`).
enum AppShellResources {
  /// `Bundle.module` of AppShell.
  static var bundle: Bundle { .module }
  /// Bundle description for `LocalizedStringResource`s that cross module boundaries.
  static var strings: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }
  /// The generated pin of the web status maps, read only by `StatusTableParityTests`.
  static var webStatusTablesURL: URL? { Bundle.module.url(forResource: "web-status-tables", withExtension: "json") }
}

/// AppShell display strings. Each member is a direct initialiser call with literal `key`, `defaultValue` and
/// `comment`, so Xcode's string extraction fills `Localizable.xcstrings`.
enum ShellStrings {
  static var targetOK: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.ok", defaultValue: "OK",
                            bundle: AppShellResources.strings,
                            comment: "Target status ok. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetWarning: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.warning", defaultValue: "Warning",
                            bundle: AppShellResources.strings,
                            comment: "Target status warning. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetCritical: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.critical", defaultValue: "Critical",
                            bundle: AppShellResources.strings,
                            comment: "Target status critical. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetUnknown: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.unknown", defaultValue: "Unknown",
                            bundle: AppShellResources.strings,
                            comment: "Target status unknown. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var targetSuppressed: LocalizedStringResource {
    LocalizedStringResource("status.targetStatus.suppressed", defaultValue: "Suppressed",
                            bundle: AppShellResources.strings,
                            comment: "Target status suppressed. Must equal the web TARGET_STATUS label (pinned).")
  }
  static var severityCritical: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.critical", defaultValue: "Critical",
                            bundle: AppShellResources.strings,
                            comment: "Alert severity critical. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityWarning: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.warning", defaultValue: "Warning",
                            bundle: AppShellResources.strings,
                            comment: "Alert severity warning. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityInfo: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.info", defaultValue: "Info",
                            bundle: AppShellResources.strings,
                            comment: "Alert severity info. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var severityUnknown: LocalizedStringResource {
    LocalizedStringResource("status.alertSeverity.unknown", defaultValue: "Unknown",
                            bundle: AppShellResources.strings,
                            comment: "Unrecognised alert severity. Must equal the web ALERT_SEVERITY label (pinned).")
  }
  static var alertSuppressed: LocalizedStringResource {
    LocalizedStringResource("status.alertState.suppressed", defaultValue: "Suppressed",
                            bundle: AppShellResources.strings,
                            comment: "Alert state: silenced or inhibited. Must equal the web ALERT_STATE label (pinned).")
  }
}
