import Foundation
import PulseKit

/// The six alert facets, in the web's canonical facet order.
public enum Facet: String, Codable, Sendable, CaseIterable {
  /// The six facets, in canonical order.
  case severity, state, group, hostService, ruleFamily, ack

  /// The route query key: `sev`, `state`, `group`, `hs`, `family`, `ack`.
  public var queryKey: String {
    switch self {
    case .severity: "sev"
    case .state: "state"
    case .group: "group"
    case .hostService: "hs"
    case .ruleFamily: "family"
    case .ack: "ack"
    }
  }
}

/// A facet selection: OR within a facet, AND across facets. An empty or missing set is no filter.
public struct FacetSelection: Hashable, Codable, Sendable {
  /// Selected raw values per facet. `ack` values are `acked` or `unacked`.
  public var values: [Facet: Set<String>]
  /// No filters.
  public static let none = FacetSelection()

  /// Creates a selection; the default is no filter.
  public init(values: [Facet: Set<String>] = [:]) {
    self.values = values
  }

  /// The total number of selected values over all facets.
  public var activeCount: Int {
    values.values.reduce(0) { $0 + $1.count }
  }

  /// `activeCount == 0`.
  public var isEmpty: Bool { activeCount == 0 }

  /// Adds `value` to `facet` when absent, else removes it. A facet left empty is dropped, so a toggle round trip
  /// gives back an equal selection.
  public mutating func toggle(_ value: String, in facet: Facet) {
    var set = values[facet] ?? []
    if set.remove(value) == nil { set.insert(value) }
    values[facet] = set.isEmpty ? nil : set
  }
}
