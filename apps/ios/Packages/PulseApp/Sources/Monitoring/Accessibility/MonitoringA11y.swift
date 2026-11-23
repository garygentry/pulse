import Foundation
import MonitoringCore
import PulseKit

/// VoiceOver labels for Overview hosts and services, phrased exactly as the web phrases them so a host reads the
/// same everywhere. Built only from the resolved wire fields; nothing here computes a status.
enum MonitoringA11y {
  /// The host cell's label: "Host <name>, <roll-up status>", then " — <class>: <rationale>" for a suppressed host or
  /// " — <roll-up reason>" when services drive the roll-up.
  static func cellLabel(_ host: HostStatus) -> String {
    let base = string(MonitoringStrings.a11yHost(host.name, statusWord(host.rollup)))
    if let suppressed = host.suppressed {
      return string(MonitoringStrings.a11yWithDetail(base, suppressionText(suppressed)))
    }
    guard let reason = rollupReason(host) else { return base }
    return string(MonitoringStrings.a11yWithDetail(base, reason))
  }

  /// "<n> of <total> services <status>" when a host's roll-up differs from its own status because of its services;
  /// `nil` otherwise (suppressed host, ok or suppressed roll-up, equal statuses, no contributing service).
  static func rollupReason(_ host: HostStatus) -> String? {
    guard let reason = OverviewGrid.rollupReason(host) else { return nil }
    return string(MonitoringStrings.a11yRollupReason(String(reason.contributing), String(reason.total),
                                                     statusWord(.known(reason.status))))
  }

  /// A service's label: "<host> / <service>, <status>", then " — <class>: <rationale>" when suppressed.
  static func serviceLabel(_ service: ServiceStatus) -> String {
    let base = string(MonitoringStrings.a11yService(service.host, service.name, statusWord(service.status)))
    guard let suppressed = service.suppressed else { return base }
    return string(MonitoringStrings.a11yWithDetail(base, suppressionText(suppressed)))
  }

  /// The lower-case status word; a status this build does not know reads as unknown.
  static func statusWord(_ status: OpenEnum<TargetStatus>) -> String {
    string(MonitoringStrings.a11yStatusWord(status.resolved))
  }

  private static func suppressionText(_ suppressed: OverviewSuppression) -> String {
    string(MonitoringStrings.a11ySuppression(suppressed.class, suppressed.rationale))
  }

  private static func string(_ resource: LocalizedStringResource) -> String { String(localized: resource) }
}

extension MonitoringA11y {
  /// A swimlane interval: "<alertname> — <target> — <start> → <end>" in estate time.
  static func swimIntervalText(_ interval: SwimInterval, tree: LaneTree?, clock: EstateClock) -> String {
    let parts = SeverityRows.describe(interval, tree: tree)
    return String(localized: MonitoringStrings.swimInterval(parts.alertname, parts.target, clock.format(parts.start),
                                                            clock.format(parts.end)))
  }
}
