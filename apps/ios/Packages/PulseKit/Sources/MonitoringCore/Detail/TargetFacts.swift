import Foundation
import PulseKit

/// The last-seen facts for a target, kept so a vanished target can still be shown.
public struct TargetFacts: Sendable, Equatable {
  /// The target.
  public let key: TargetKey
  /// The last-seen display name.
  public let name: String
  /// The last-seen overview host (hosts only).
  public let overviewHost: HostStatus?
  /// The last-seen overview service (services only).
  public let overviewService: ServiceStatus?
  /// The last-seen estate host (hosts only).
  public let estateHost: EstateHost?
  /// The last-seen estate service (services only).
  public let estateService: EstateService?

  public init(key: TargetKey, name: String, overviewHost: HostStatus?, overviewService: ServiceStatus?,
              estateHost: EstateHost?, estateService: EstateService?) {
    self.key = key
    self.name = name
    self.overviewHost = overviewHost
    self.overviewService = overviewService
    self.estateHost = estateHost
    self.estateService = estateService
  }
}

extension TargetFacts {
  /// Facts for `key` from current values, or `nil` when neither value contains it. `name` comes from the overview
  /// row, else the estate entity. Lookup is by drilldown id only; the first match wins.
  public static func capture(_ key: TargetKey, overview: OverviewSnapshotV2?, estate: EstatePayload?) -> TargetFacts? {
    switch key.kind {
    case .host:
      let row = overview?.hosts.first { $0.drilldownId == key.id }
      let declared = estate?.estate.hosts.first { $0.drilldownId == key.id }
      guard let name = row?.name ?? declared?.name else { return nil }
      return TargetFacts(key: key, name: name, overviewHost: row, overviewService: nil, estateHost: declared,
                         estateService: nil)
    case .service:
      let row = TargetLookup.overviewService(key.id, in: overview)?.service
      let declared = estate?.estate.services.first { $0.drilldownId == key.id }
      guard let name = row?.name ?? declared?.name else { return nil }
      return TargetFacts(key: key, name: name, overviewHost: nil, overviewService: row, estateHost: nil,
                         estateService: declared)
    }
  }

  /// Every host and service key in either value: overview hosts each followed by their services, then estate hosts
  /// and services not already listed, in model order. Duplicates are listed once.
  public static func allKeys(overview: OverviewSnapshotV2?, estate: EstatePayload?) -> [TargetKey] {
    var seen = Set<TargetKey>()
    var keys: [TargetKey] = []
    func add(_ key: TargetKey) { if seen.insert(key).inserted { keys.append(key) } }
    for host in overview?.hosts ?? [] {
      add(TargetKey(kind: .host, id: host.drilldownId))
      for service in host.services { add(TargetKey(kind: .service, id: service.drilldownId)) }
    }
    for host in estate?.estate.hosts ?? [] { add(TargetKey(kind: .host, id: host.drilldownId)) }
    for service in estate?.estate.services ?? [] { add(TargetKey(kind: .service, id: service.drilldownId)) }
    return keys
  }
}

/// Opaque drilldown-id lookups shared by target detail and facts capture.
enum TargetLookup {
  /// The first overview service with `id`, with the host that contains it.
  static func overviewService(_ id: String, in overview: OverviewSnapshotV2?) -> (host: HostStatus, service: ServiceStatus)? {
    for host in overview?.hosts ?? [] {
      if let service = host.services.first(where: { $0.drilldownId == id }) { return (host, service) }
    }
    return nil
  }
}
