import Foundation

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
}
