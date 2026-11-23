import Foundation
import PulseKit

/// The estate after a search. With an empty query every collection is the model's own array.
public struct FilteredEstate: Sendable, Equatable {
  public let hosts: [EstateHost]
  public let services: [EstateService]
  public let channels: [EstateChannel]
  public let routingOverrides: [RoutingOverride]
  public let suppressions: [EstateSuppressionRule]
  /// The normalised needle (trimmed, lower-cased); `""` when not filtering.
  public let query: String
  /// `false` for an empty or whitespace-only query.
  public let isFiltered: Bool

  /// `drilldownId`s of the surviving hosts and services; `nil` when not filtering.
  public var matchedIDs: Set<String>? {
    guard isFiltered else { return nil }
    var ids = Set(hosts.map(\.drilldownId))
    for service in services { ids.insert(service.drilldownId) }
    return ids
  }
}

/// The Estate search: a case-insensitive substring match over every estate collection.
public enum EstateSearch {
  /// Case-insensitive substring match, one linear pass per collection:
  /// - services: `name`, `kind`, `host`, `provenance.file`;
  /// - hosts: kept if `name`, `collectionClass` or `provenance.file` matches, or a surviving service's `host` equals
  ///   the host's `name`;
  /// - channels: `name`, `kind`, `provenance.file`;
  /// - routing overrides: `severity`, each channel, `provenance.file`;
  /// - suppressions: `target`, `class`, `rationale`, `provenance.file`.
  ///
  /// The needle is trimmed and lower-cased; each non-empty field is lower-cased and matched as a contiguous UTF-16
  /// subsequence. Order within each collection is the model's order.
  public static func filter(_ model: WebEstateModel, query: String) -> FilteredEstate {
    let needle = normalise(query)
    guard !needle.isEmpty else {
      return FilteredEstate(hosts: model.hosts, services: model.services, channels: model.channels,
                            routingOverrides: model.routingOverrides, suppressions: model.suppressions,
                            query: "", isFiltered: false)
    }
    let services = model.services.filter {
      matches([$0.name, $0.kind, $0.host, $0.provenance.file], needle)
    }
    let serviceHosts = Set(services.map(\.host))
    let hosts = model.hosts.filter { serviceHosts.contains($0.name) || hostMatchesSelf($0, needle: needle) }
    let channels = model.channels.filter {
      matches([$0.name, $0.kind.rawValue, $0.provenance.file], needle)
    }
    let overrides = model.routingOverrides.filter {
      matches([$0.severity] + $0.channels + [$0.provenance.file], needle)
    }
    let suppressions = model.suppressions.filter {
      matches([$0.target, $0.class.rawValue, $0.rationale, $0.provenance.file], needle)
    }
    return FilteredEstate(hosts: hosts, services: services, channels: channels, routingOverrides: overrides,
                          suppressions: suppressions, query: needle, isFiltered: true)
  }

  /// The search needle: trimmed and lower-cased.
  static func normalise(_ query: String) -> String {
    query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }

  /// `true` when the host matches the normalised `needle` on its own fields, without the help of a service. An empty
  /// needle matches every host.
  static func hostMatchesSelf(_ host: EstateHost, needle: String) -> Bool {
    needle.isEmpty || matches([host.name, host.collectionClass.rawValue, host.provenance.file], needle)
  }

  private static func matches(_ fields: [String], _ needle: String) -> Bool {
    fields.contains { !$0.isEmpty && CodeUnitOrder.contains($0.lowercased(), needle) }
  }
}
