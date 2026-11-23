import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("AlertFacets")
struct AlertFacetsTests {
  typealias B = AlertsBuilders

  static let payload = B.payload(
    alerts: [
      B.alert("1", name: "HostDown", severity: "critical", state: "firing", target: B.host("host:web01")),
      B.alert("2", name: "DiskFull", severity: "warning", state: "firing", group: nil, acked: true),
      B.alert("3", name: "HostDown", severity: "critical", state: "silenced",
              target: B.endpoint("web01/grafana")),
      B.alert("4", name: "Paged", severity: "page", state: "firing", target: B.service("svc:web01/api")),
    ],
    rules: [B.rule("HostDown", family: "hosts"), B.rule("DiskFull", family: "disks")])

  func matching(_ selection: FacetSelection) -> [String] {
    Self.payload.alerts.filter { AlertFacets.matches($0, selection, in: Self.payload) }.map(\.fingerprint)
  }

  @Test("OR within a facet")
  func orWithin() {
    #expect(matching(FacetSelection(values: [.severity: ["critical", "warning"]])) == ["1", "2", "3"])
  }

  @Test("AND across facets")
  func andAcross() {
    #expect(matching(FacetSelection(values: [.severity: ["critical"], .state: ["firing"]])) == ["1"])
  }

  @Test("An empty selection matches every alert, and an empty set is no constraint")
  func emptyMatchesAll() {
    #expect(matching(.none) == ["1", "2", "3", "4"])
    #expect(matching(FacetSelection(values: [.severity: []])) == ["1", "2", "3", "4"])
  }

  @Test("The ack facet filters acked and unacked")
  func ackFacet() {
    #expect(matching(FacetSelection(values: [.ack: [AlertFacets.acked]])) == ["2"])
    #expect(matching(FacetSelection(values: [.ack: [AlertFacets.unacked]])) == ["1", "3", "4"])
  }

  @Test("An unknown severity appears raw in values and filters")
  func unknownSeverity() {
    let values = AlertFacets.values(Self.payload)
    #expect(values[.severity] == ["critical", "warning", "page"])
    #expect(matching(FacetSelection(values: [.severity: ["page"]])) == ["4"])
    #expect(matching(FacetSelection(values: [.severity: ["Page"]])).isEmpty)
  }

  @Test("An endpoint target's value is endpoint:<id>")
  func endpointValue() {
    #expect(AlertFacets.hostServiceValue(B.endpoint("web01/grafana")) == "endpoint:web01/grafana")
    #expect(AlertFacets.hostServiceValue(B.host("host:web01")) == "host:web01")
    #expect(AlertFacets.hostServiceValue(TargetRef(id: "x", kind: OpenEnum(rawValue: "probe"))) == "x")
    #expect(AlertFacets.hostServiceValue(nil) == nil)
    let values = AlertFacets.values(Self.payload)
    #expect(values[.hostService] == ["host:web01", "endpoint:web01/grafana", "svc:web01/api"])
  }

  @Test("Values carry group, family and state first-seen; a nil group gives no value")
  func otherValues() {
    let values = AlertFacets.values(Self.payload)
    #expect(values[.group] == ["pulse-hosts"])
    #expect(values[.ruleFamily] == ["hosts", "disks", "ungrouped"])
    #expect(values[.state] == ["firing", "silenced"])
    #expect(values[.ack] == ["unacked", "acked"])
    #expect(matching(FacetSelection(values: [.group: ["pulse-hosts"]])) == ["1", "3", "4"])
  }

  @Test("A stale value matches nothing")
  func staleValue() {
    #expect(matching(FacetSelection(values: [.hostService: ["host:gone"]])).isEmpty)
    #expect(matching(FacetSelection(values: [.group: ["nope"]])).isEmpty)
  }

  @Test("values returns all six keys for an empty payload")
  func emptyPayload() {
    let values = AlertFacets.values(B.payload())
    #expect(Set(values.keys) == Set(Facet.allCases))
    let allEmpty = values.values.allSatisfy { $0.isEmpty }
    #expect(allEmpty)
  }

  @Test("resolveTargetAlias examples")
  func targetAlias() {
    let available = ["host:web01", "endpoint:web01/grafana"]
    #expect(AlertFacets.resolveTargetAlias("host:web01", available: available) == ["host:web01"])
    #expect(AlertFacets.resolveTargetAlias("web01/grafana", available: available) == ["endpoint:web01/grafana"])
    #expect(AlertFacets.resolveTargetAlias("host:gone", available: available) == ["host:gone"])
    #expect(AlertFacets.resolveTargetAlias("host:web01", available: []) == ["host:web01"])
    #expect(AlertFacets.resolveTargetAlias("", available: available) == [""])
  }
}
