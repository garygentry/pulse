import MonitoringCore

/// The only element type Monitoring places in a route destination path or pushes with `NavigationLink(value:)`.
/// `MonitoringHost` installs `.navigationDestination(for: MonitoringDestination.self)` for each section root.
public enum MonitoringDestination: Hashable, Codable, Sendable {
  /// Alert detail for `fingerprint`.
  case alert(fingerprint: String)
  /// Target detail for the key.
  case target(TargetKey)
}
