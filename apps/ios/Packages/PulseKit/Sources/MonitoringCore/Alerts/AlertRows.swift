import Foundation
import PulseKit

/// One label or annotation row. Values are shown in full.
public struct AlertKeyValue: Sendable, Equatable, Identifiable {
  public enum Kind: String, Sendable { case label, annotation }
  /// `"l-<key>"` / `"a-<key>"`.
  public var id: String { (kind == .label ? "l-" : "a-") + key }
  public let kind: Kind
  public let key: String
  public let value: String

  public init(kind: Kind, key: String, value: String) {
    self.kind = kind
    self.key = key
    self.value = value
  }
}

/// One Catalog row, identified by `(group, name, ordinal)`.
public struct RuleRow: Sendable, Equatable, Identifiable {
  /// `"<group>|<name>|<ordinal>"`; `ordinal` is the occurrence index of `(group, name)` in server order.
  public var id: String { "\(rule.group)|\(rule.name)|\(ordinal)" }
  public let rule: RuleState
  public let ordinal: Int
  /// `rule.health.resolved == .unhealthy`.
  public let isUnhealthy: Bool

  public init(rule: RuleState, ordinal: Int) {
    self.rule = rule
    self.ordinal = ordinal
    self.isUnhealthy = rule.health.resolved == .unhealthy
  }
}

/// Alert row helpers.
public enum AlertRows {
  /// `"<s>s"`, `"<m>m"`, `"<h>h"`, `"<d>d"`; unparseable → `"—"`; a future start → `"0s"`.
  public static func ageText(startsAt: WireTimestamp, now: Date) -> String {
    guard let start = startsAt.date else { return EstateClock.unparseable }
    let elapsed = now.timeIntervalSince(start)
    let secs = elapsed.isFinite ? max(0, Int(floor(elapsed))) : 0
    if secs < 60 { return "\(secs)s" }
    let minutes = secs / 60
    if minutes < 60 { return "\(minutes)m" }
    let hours = minutes / 60
    if hours < 24 { return "\(hours)h" }
    return "\(hours / 24)d"
  }

  /// `annotations["summary"] ?? annotations["description"] ?? "—"`. An empty summary is kept.
  public static func summaryText(_ alert: ActiveAlert) -> String {
    alert.annotations["summary"] ?? alert.annotations["description"] ?? "—"
  }

  /// Labels then annotations, each sorted by the UTF-16 code units of the key.
  public static func keyValues(_ alert: ActiveAlert) -> [AlertKeyValue] {
    func rows(_ map: [String: String], _ kind: AlertKeyValue.Kind) -> [AlertKeyValue] {
      map.keys.sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
        .map { AlertKeyValue(kind: kind, key: $0, value: map[$0] ?? "") }
    }
    return rows(alert.labels, .label) + rows(alert.annotations, .annotation)
  }

  /// Catalog rows in server order.
  public static func ruleRows(_ payload: AlertsPayload) -> [RuleRow] {
    var seen: [String: Int] = [:]
    seen.reserveCapacity(payload.rules.count)
    return payload.rules.map { rule in
      let key = rule.group + "\u{0}" + rule.name
      let ordinal = seen[key, default: 0]
      seen[key] = ordinal + 1
      return RuleRow(rule: rule, ordinal: ordinal)
    }
  }
}
