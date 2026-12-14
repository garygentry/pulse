import Foundation
import PulseKit

/// The default silence scope for an alert, identical to the web's default so a silence made from a notification
/// or widget covers the same alerts as one made in the web dialog.
public enum SilenceScope {
  static let alertname = "alertname"
  static let host = "host"
  static let service = "service"

  /// Exact-match matchers for `labels`:
  /// - a non-empty `host` gives `[alertname, host]`, plus `service` when it is non-empty;
  /// - otherwise `alertname` first, then every other label by name in UTF-16 code-unit order (empty values kept);
  /// - at most `MutationLimits.matchersMax` matchers.
  ///
  /// Matchers that break a server bound are not removed; callers validate the result. Nil when there is no
  /// non-empty `alertname`.
  public static func `default`(labels: [String: String]) -> [SilenceMatcherInput]? {
    guard let name = labels[alertname], !name.isEmpty else { return nil }
    let first = SilenceMatcherInput(name: alertname, value: name)
    if let hostValue = labels[host], !hostValue.isEmpty {
      var scope = [first, SilenceMatcherInput(name: host, value: hostValue)]
      if let serviceValue = labels[service], !serviceValue.isEmpty {
        scope.append(SilenceMatcherInput(name: service, value: serviceValue))
      }
      return scope
    }
    let rest = labels.keys
      .filter { $0 != alertname }
      .sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
      .map { SilenceMatcherInput(name: $0, value: labels[$0] ?? "") }
    return Array(([first] + rest).prefix(MutationLimits.matchersMax))
  }
}
