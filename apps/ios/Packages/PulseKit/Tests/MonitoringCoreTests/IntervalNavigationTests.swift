import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("IntervalNavigation opens the single matching alert, else the filtered Firing tab")
struct IntervalNavigationTests {
  typealias B = TimelineBuilders

  static let web = AlertsBuilders.host("host:web01")

  /// A lane labelled like the 04 example: `DiskFull`, warning, host `web01`.
  static func lane(_ id: String = "lane-1", target: TargetRef? = web, host: String? = "web01",
                   instance: String? = nil) -> AlertHistoryLane {
    AlertHistoryLane(alertname: "DiskFull", attribution: .known(.matched), id: id,
                     intervals: [B.interval(1000, 2000)],
                     labels: LaneLabels(alertname: "DiskFull", host: host, instance: instance, service: nil,
                                        severity: "warning"),
                     provenance: "vmalert", severity: .known(.warning), target: target)
  }

  static func interval(laneID: String = "lane-1", target: TargetRef? = web,
                       severity: SeverityKey = .warning) -> SwimInterval {
    SwimInterval(laneID: laneID, alertname: "DiskFull", severity: severity, target: target, unmatched: false,
                 start: 1000, end: 2000)
  }

  static func alert(_ fp: String, name: String = "DiskFull", severity: String = "warning",
                    labels: [String: String] = ["host": "web01"], historyTarget: TargetRef? = nil) -> ActiveAlert {
    ActiveAlert(ack: nil, annotations: [:], fingerprint: fp, group: "g",
                historyRef: historyTarget.map { HistoryRef(queryId: "alerts.firing", target: $0) },
                inhibitedBy: [], labels: labels.merging(["alertname": name]) { a, _ in a }, name: name,
                receivers: [], severity: severity, silencedBy: [], startsAt: "2026-01-01T00:00:00.000Z",
                state: .known(.firing), target: nil)
  }

  static let hostFiring = IntervalTarget.firing(FacetSelection(values: [.hostService: ["host:web01"]]))

  func target(_ interval: SwimInterval = interval(), lanes: [AlertHistoryLane] = [lane()],
              alerts: [ActiveAlert]) -> IntervalTarget {
    IntervalNavigation.target(for: interval, in: B.payload(lanes), alerts: alerts)
  }

  @Test("The DiskFull/web01 example: two alerts → firing host:web01; one → alert detail")
  func example() {
    let two = target(alerts: [Self.alert("0123456789abcdef"), Self.alert("fedcba9876543210")])
    #expect(two == Self.hostFiring)
    let one = target(alerts: [Self.alert("0123456789abcdef")])
    #expect(one == .alertDetail(fingerprint: "0123456789abcdef"))
  }

  @Test("Zero matches → firing; a mismatched name, severity, label or instance does not match")
  func zeroMatches() {
    let mismatches = [
      Self.alert("a", name: "HostDown"),
      Self.alert("b", severity: "critical"),
      Self.alert("c", labels: ["host": "web02"]),
      Self.alert("d", labels: ["host": "web01", "instance": "x:9100"]),
      Self.alert("e", labels: [:]),
    ]
    let result = target(alerts: mismatches)
    #expect(result == Self.hostFiring)
  }

  @Test("Matching ignores unrelated alerts and keeps the single own-lane alert")
  func oneAmongOthers() {
    let result = target(alerts: [Self.alert("x", name: "Other"), Self.alert("one"), Self.alert("y", severity: "info")])
    #expect(result == .alertDetail(fingerprint: "one"))
  }

  @Test("Both targets known and different → no match; either nil → the tuple suffices")
  func targetDisambiguation() {
    let other = AlertsBuilders.host("host:web02")
    let different = target(alerts: [Self.alert("a", historyTarget: other)])
    #expect(different == Self.hostFiring)
    let same = target(alerts: [Self.alert("a", historyTarget: Self.web)])
    #expect(same == .alertDetail(fingerprint: "a"))
    let laneUntargeted = target(Self.interval(target: nil), lanes: [Self.lane(target: nil)],
                                alerts: [Self.alert("a", historyTarget: other)])
    #expect(laneUntargeted == .alertDetail(fingerprint: "a"))
  }

  @Test("A missing lane falls back to firing even when an alert would match")
  func missingLane() {
    let result = target(Self.interval(laneID: "gone"), alerts: [Self.alert("a")])
    #expect(result == Self.hostFiring)
  }

  @Test("Target present → hostService facet; target nil → severity facet")
  func fallbackFacet() {
    let untargeted = target(Self.interval(target: nil, severity: .critical), alerts: [])
    #expect(untargeted == .firing(FacetSelection(values: [.severity: ["critical"]])))
    let unknown = target(Self.interval(target: nil, severity: .unknown), lanes: [], alerts: [])
    #expect(unknown == .firing(FacetSelection(values: [.severity: ["unknown"]])))
    let service = target(Self.interval(target: AlertsBuilders.service("svc:web01/nginx")), alerts: [])
    #expect(service == .firing(FacetSelection(values: [.hostService: ["svc:web01/nginx"]])))
  }

  @Test("An endpoint target uses the endpoint: prefix")
  func endpointPrefix() {
    let endpoint = AlertsBuilders.endpoint("https-web01")
    let result = target(Self.interval(target: endpoint), lanes: [Self.lane(target: endpoint)], alerts: [])
    #expect(result == .firing(FacetSelection(values: [.hostService: ["endpoint:https-web01"]])))
    let selection = IntervalNavigation.firingSelection(for: Self.interval(target: endpoint))
    #expect(selection.values[.hostService] == ["endpoint:https-web01"])
  }

  @Test("Empty alerts always yields firing")
  func emptyAlerts() {
    let result = target(alerts: [])
    #expect(result == Self.hostFiring)
  }
}
