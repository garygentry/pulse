import MonitoringCore

/// The only element type Monitoring places in a route destination path or pushes with `NavigationLink(value:)`.
/// Each section root installs `.navigationDestination(for: MonitoringDestination.self)`.
public enum MonitoringDestination: Hashable, Codable, Sendable {
  /// Alert detail for `fingerprint`.
  case alert(fingerprint: String)
  /// Target detail for the key.
  case target(TargetKey)
}
