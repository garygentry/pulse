import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("AlertRows")
struct AlertRowsTests {
  static let start = "2026-03-01T00:00:00Z"
  static let startDate = Date(timeIntervalSince1970: 1_772_323_200)

  static func alert(labels: [String: String] = [:], annotations: [String: String] = [:]) -> ActiveAlert {
    let a = AlertsBuilders.alert("0000000000000001")
    return ActiveAlert(ack: nil, annotations: annotations, fingerprint: a.fingerprint, group: a.group,
                       historyRef: nil, inhibitedBy: [], labels: labels, name: a.name, receivers: [],
                       severity: a.severity, silencedBy: [], startsAt: a.startsAt, state: a.state, target: nil)
  }

  static func rule(group: String, name: String, health: String) -> RuleState {
    RuleState(deadman: false, family: "f", group: group, health: OpenEnum(rawValue: health), lastError: nil,
              lastEvaluationAt: nil, name: name, state: "inactive")
  }

  @Test("ageText buckets", arguments: [
    (0, "0s"), (59, "59s"), (60, "1m"), (3599, "59m"), (3600, "1h"), (86_399, "23h"), (86_400, "1d"),
    (200_000, "2d"),
  ])
  func ageBuckets(_ seconds: Int, _ expected: String) {
    #expect(Self.startDate == Self.start.date)
    let now = Self.startDate.addingTimeInterval(TimeInterval(seconds))
    #expect(AlertRows.ageText(startsAt: Self.start, now: now) == expected)
  }

  @Test("A future start is 0s and an unparseable one is a dash")
  func ageEdges() {
    #expect(AlertRows.ageText(startsAt: Self.start, now: Self.startDate.addingTimeInterval(-10)) == "0s")
    #expect(AlertRows.ageText(startsAt: "not-a-time", now: Self.startDate) == "—")
  }

  @Test("summaryText falls back summary, description, dash and keeps an empty summary")
  func summaryFallback() {
    #expect(AlertRows.summaryText(Self.alert(annotations: ["summary": "s", "description": "d"])) == "s")
    #expect(AlertRows.summaryText(Self.alert(annotations: ["description": "d"])) == "d")
    #expect(AlertRows.summaryText(Self.alert()) == "—")
    #expect(AlertRows.summaryText(Self.alert(annotations: ["summary": "", "description": "d"])) == "")
  }

  @Test("keyValues lists labels then annotations, keys in UTF-16 order")
  func keyValuesOrder() {
    let a = Self.alert(labels: ["b": "2", "B": "1", "a": "0", "é": "x"], annotations: ["z": "9", "summary": "s"])
    let rows = AlertRows.keyValues(a)
    #expect(rows.map(\.id) == ["l-B", "l-a", "l-b", "l-é", "a-summary", "a-z"])
    #expect(rows.first?.kind == .label && rows.last?.kind == .annotation)
    #expect(rows.first?.value == "1")
    #expect(AlertRows.keyValues(Self.alert()).isEmpty)
  }

  @Test("ruleRows keeps server order with per-(group, name) ordinals")
  func ruleOrdinals() {
    let p = AlertsPayload(
      alertmanager: AlertsBuilders.availability(), alerts: [], generatedAt: "2026-01-01T00:00:00.000Z",
      rules: [Self.rule(group: "g", name: "A", health: "healthy"), Self.rule(group: "g", name: "B", health: "unhealthy"),
              Self.rule(group: "g", name: "A", health: "unknown"), Self.rule(group: "h", name: "A", health: "x")],
      silences: [], vmalert: AlertsBuilders.availability())
    let rows = AlertRows.ruleRows(p)
    #expect(rows.map(\.id) == ["g|A|0", "g|B|0", "g|A|1", "h|A|0"])
    #expect(rows.map(\.isUnhealthy) == [false, true, false, false])
  }
}
