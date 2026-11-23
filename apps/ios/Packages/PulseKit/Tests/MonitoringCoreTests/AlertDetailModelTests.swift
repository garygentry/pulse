import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("AlertDetailModel")
struct AlertDetailModelTests {
  static let unavailable = PartState.unavailable(lastGoodAt: nil, message: nil)

  static func alert(_ fp: String, name: String = "HostDown", severity: String = "critical",
                    target: TargetRef? = AlertsBuilders.host("web01"), historyTarget: TargetRef?? = .none,
                    labels: [String: String] = [:], silencedBy: [String] = []) -> ActiveAlert {
    let ref: HistoryRef?
    switch historyTarget {
    case .none: ref = nil
    case .some(let t): ref = HistoryRef(queryId: "alerts.firing", target: t)
    }
    return ActiveAlert(ack: nil, annotations: [:], fingerprint: fp, group: nil, historyRef: ref, inhibitedBy: [],
                       labels: labels, name: name, receivers: ["ops"], severity: severity, silencedBy: silencedBy,
                       startsAt: "2026-01-01T00:00:00Z", state: OpenEnum(rawValue: "firing"), target: target)
  }

  static func build(_ fp: String, alerts: AlertsPayload?, memory: ActiveAlert? = nil) -> AlertDetailModel {
    AlertDetailModel.build(fingerprint: fp, alerts: alerts, alertsPart: .current, estate: nil,
                           estatePart: Self.unavailable, memory: memory)
  }

  @Test("A current alert is active with related, silences, routing and history key")
  func current() {
    let host = AlertsBuilders.host("web01")
    let subject = Self.alert("a", historyTarget: .some(host),
                             labels: ["host": "web01", "instance": "i", "service": "s", "severity": "ignored"],
                             silencedBy: ["s1", "gone", "s1"])
    let other = Self.alert("b", target: host)
    let elsewhere = Self.alert("c", target: AlertsBuilders.host("web02"))
    let payload = AlertsBuilders.payload(alerts: [subject, other, elsewhere],
                                         silences: [AlertsBuilders.silence("s1"), AlertsBuilders.silence("s2")])
    let m = Self.build("a", alerts: payload)
    #expect(m.presence == .active(subject))
    #expect(m.related.map(\.fingerprint) == ["b"])
    #expect(m.silences.map(\.id) == ["s1", "s1"])
    #expect(m.missingSilenceCount == 1)
    #expect(m.routing?.intent.severity == "critical")
    #expect(m.routing?.expectedPart == Self.unavailable)
    #expect(m.historyKey == AlertLaneKey(
      alertname: "HostDown", target: host,
      labels: LaneLabels(alertname: "HostDown", host: "web01", instance: "i", service: "s", severity: "critical")))
    #expect(m.alertsPart == .current)
    #expect(m.fingerprint == "a")
  }

  @Test("A gone alert with memory is no longer active and keeps its sections")
  func memoryOnly() {
    let remembered = Self.alert("a", historyTarget: .some(nil))
    let other = Self.alert("b")
    let m = Self.build("a", alerts: AlertsBuilders.payload(alerts: [other]), memory: remembered)
    #expect(m.presence == .noLongerActive(lastSeen: remembered))
    #expect(m.related.map(\.fingerprint) == ["b"])
    #expect(m.routing != nil)
    #expect(m.historyKey?.target == nil)
    #expect(m.historyKey?.alertname == "HostDown")
  }

  @Test("A link with nothing known has empty sections and no history key")
  func nothingKnown() {
    let m = Self.build("zzz", alerts: AlertsBuilders.payload(alerts: [Self.alert("b")]))
    #expect(m.presence == .noLongerActive(lastSeen: nil))
    #expect(m.related.isEmpty && m.silences.isEmpty && m.missingSilenceCount == 0)
    #expect(m.routing == nil)
    #expect(m.historyKey == nil)
  }

  @Test("No alerts value and no memory is no longer active with nothing")
  func alertsNil() {
    let m = AlertDetailModel.build(fingerprint: "a", alerts: nil, alertsPart: Self.unavailable, estate: nil,
                                   estatePart: Self.unavailable, memory: nil)
    #expect(m.presence == .noLongerActive(lastSeen: nil))
    #expect(m.routing == nil && m.historyKey == nil && m.related.isEmpty)
    #expect(m.alertsPart == Self.unavailable)
  }

  @Test("The heartbeat alert is found")
  func heartbeatFound() {
    let heartbeat = Self.alert("hb", name: "DeadMansSwitch", severity: "deadman", target: nil)
    let m = Self.build("hb", alerts: AlertsBuilders.payload(alerts: [heartbeat],
                                                            rules: [AlertsBuilders.rule("DeadMansSwitch", family: "x",
                                                                                        deadman: true)]))
    #expect(m.presence == .active(heartbeat))
    #expect(m.routing?.specialCase == .heartbeat)
    #expect(m.related.isEmpty)
  }

  @Test("No historyRef gives no history key")
  func noHistoryRef() {
    let a = Self.alert("a", historyTarget: .none)
    let m = Self.build("a", alerts: AlertsBuilders.payload(alerts: [a]))
    #expect(m.historyKey == nil)
  }

  @Test("AlertLaneKey is Hashable")
  func laneKeyHashable() {
    let key = AlertLaneKey(alertname: "A", target: nil,
                           labels: LaneLabels(alertname: "A", host: nil, instance: nil, service: nil, severity: "x"))
    let set: Set<AlertLaneKey> = [key, key]
    #expect(set.count == 1)
  }
}
