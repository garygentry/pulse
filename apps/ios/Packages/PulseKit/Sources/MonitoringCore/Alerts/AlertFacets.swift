import Foundation
import PulseKit

/// Facet values and matching over an alerts payload.
public enum AlertFacets {
  /// The ack facet's two values.
  public static let acked = "acked", unacked = "unacked"

  /// The host/service facet value of a target: `"endpoint:" + id` for an endpoint, else `id` (unknown kinds too).
  public static func hostServiceValue(_ target: TargetRef?) -> String? {
    guard let target else { return nil }
    return target.kind.known == .endpoint ? "endpoint:" + target.id : target.id
  }

  /// One alert's value for one facet; `nil` is no value (a null group or target).
  public static func value(of alert: ActiveAlert, for facet: Facet, families: RuleFamilyIndex) -> String? {
    switch facet {
    case .severity: alert.severity
    case .state: alert.state.rawValue
    case .group: alert.group
    case .hostService: hostServiceValue(alert.target)
    case .ruleFamily: families.family(of: alert.name)
    case .ack: alert.ack != nil ? acked : unacked
    }
  }

  /// Distinct values per facet over every alert (heartbeat included), first-seen order, all six keys present.
  public static func values(_ payload: AlertsPayload) -> [Facet: [String]] {
    let families = RuleFamilyIndex(payload.rules)
    var ordered: [Facet: [String]] = [:]
    var seen: [Facet: Set<String>] = [:]
    for facet in Facet.allCases {
      ordered[facet] = []
      seen[facet] = []
    }
    for alert in payload.alerts {
      for facet in Facet.allCases {
        guard let value = value(of: alert, for: facet, families: families) else { continue }
        if seen[facet, default: []].insert(value).inserted {
          ordered[facet, default: []].append(value)
        }
      }
    }
    return ordered
  }

  /// OR within a facet, AND across facets; an empty set for a facet is no constraint. Builds a rule index per call.
  public static func matches(_ alert: ActiveAlert, _ selection: FacetSelection, in payload: AlertsPayload) -> Bool {
    matches(alert, selection, families: RuleFamilyIndex(payload.rules))
  }

  /// As `matches(_:_:in:)` with a prebuilt rule index; loops call this one.
  public static func matches(_ alert: ActiveAlert, _ selection: FacetSelection, families: RuleFamilyIndex) -> Bool {
    for facet in Facet.allCases {
      guard let selected = selection.values[facet], !selected.isEmpty else { continue }
      guard let value = value(of: alert, for: facet, families: families), selected.contains(value) else {
        return false
      }
    }
    return true
  }

  /// The host/service values a route `target=<id>` alias selects, given the payload's host/service values
  /// (`[]` when no payload is loaded): the matching values among `id` and `endpoint:<id>`, else `[id]`.
  public static func resolveTargetAlias(_ id: String, available: [String]) -> Set<String> {
    var expanded = [id]
    let endpoint = "endpoint:" + id
    if endpoint != id { expanded.append(endpoint) }
    let matching = expanded.filter(available.contains)
    return matching.isEmpty ? [id] : Set(matching)
  }
}
