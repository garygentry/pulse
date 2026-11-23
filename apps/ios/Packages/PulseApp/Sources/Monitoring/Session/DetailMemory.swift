import Foundation
import MonitoringCore
import PulseKit

/// Last-seen subjects for "no longer active" and "not in the current estate". In memory and session-scoped; nothing
/// is written to disk. Concurrency: `@MainActor`.
@MainActor
public final class DetailMemory {
  static let maxAlerts = ContractLimits.alerts
  static let maxTargets = ContractLimits.overviewHosts + ContractLimits.overviewServices

  private var alerts: [String: ActiveAlert] = [:]
  /// Fingerprints, oldest first.
  private var alertOrder: [String] = []
  private var targets: [TargetKey: TargetFacts] = [:]
  /// Target keys, oldest first.
  private var targetOrder: [TargetKey] = []

  public init() {}

  /// Records every alert in an applied alerts value (bounded to the contract cap, oldest evicted). Alerts absent
  /// from `alerts` are kept.
  public func remember(alerts incoming: [ActiveAlert]) {
    Self.insert(incoming.map { ($0.fingerprint, $0) }, into: &alerts, order: &alertOrder, cap: Self.maxAlerts)
  }

  /// Records facts for every host and service in applied overview and estate values (bounded, oldest evicted).
  /// A `nil` argument contributes nothing.
  public func remember(overview: OverviewSnapshotV2?, estate: EstatePayload?) {
    let entries = TargetFacts.allKeys(overview: overview, estate: estate).compactMap { key in
      TargetFacts.capture(key, overview: overview, estate: estate).map { (key, $0) }
    }
    Self.insert(entries, into: &targets, order: &targetOrder, cap: Self.maxTargets)
  }

  /// The last-seen alert for `fingerprint`, if any.
  public func alert(_ fingerprint: String) -> ActiveAlert? { alerts[fingerprint] }

  /// The last-seen facts for `key`, if any.
  public func target(_ key: TargetKey) -> TargetFacts? { targets[key] }

  /// Inserts or replaces each entry and moves it to newest, in entry order (a repeated key ends at its last
  /// position), then evicts the oldest while over `cap`. Linear in the stored plus incoming count.
  private static func insert<Key: Hashable, Value>(_ entries: [(Key, Value)], into storage: inout [Key: Value],
                                                   order: inout [Key], cap: Int) {
    guard !entries.isEmpty else { return }
    var lastIndex: [Key: Int] = [:]
    for (index, entry) in entries.enumerated() {
      lastIndex[entry.0] = index
      storage[entry.0] = entry.1
    }
    var newOrder = order.filter { lastIndex[$0] == nil }
    for (index, entry) in entries.enumerated() where lastIndex[entry.0] == index { newOrder.append(entry.0) }
    let overflow = newOrder.count - cap
    if overflow > 0 {
      for key in newOrder.prefix(overflow) { storage[key] = nil }
      newOrder.removeFirst(overflow)
    }
    order = newOrder
  }
}
