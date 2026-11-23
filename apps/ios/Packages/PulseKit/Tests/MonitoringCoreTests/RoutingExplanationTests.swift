import Foundation
import PulseKit
import PulseMock
import Testing
@testable import MonitoringCore

@Suite("RoutingExplanation and RoutingTaxonomy")
struct RoutingExplanationTests {
  static func estate(overrides: [(String, [String])]) throws -> EstatePayload {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.estate.rawValue, kind: .response, scenario: "typical")
    let base = try JSONDecoder().decode(EstatePayload.self, from: catalog.data(for: entry))
    let provenance = Provenance(col: 1, file: "estate.yaml", line: 1, path: "routing_overrides")
    let m = base.estate
    let model = WebEstateModel(
      bundleId: m.bundleId, channels: m.channels, estate: m.estate, formatVersion: m.formatVersion, hosts: m.hosts,
      routingOverrides: overrides.map { RoutingOverride(channels: $0.1, provenance: provenance, severity: $0.0) },
      services: m.services, suppressions: m.suppressions)
    return EstatePayload(coverage: base.coverage, declaredVersusScraped: base.declaredVersusScraped, estate: model,
                         findings: base.findings, generatedAt: base.generatedAt, liveTargets: base.liveTargets)
  }

  static func alert(severity: String, receivers: [String]) -> ActiveAlert {
    let a = AlertsBuilders.alert("0000000000000001", severity: severity)
    return ActiveAlert(ack: a.ack, annotations: a.annotations, fingerprint: a.fingerprint, group: a.group,
                       historyRef: a.historyRef, inhibitedBy: a.inhibitedBy, labels: a.labels, name: a.name,
                       receivers: receivers, severity: severity, silencedBy: a.silencedBy, startsAt: a.startsAt,
                       state: a.state, target: a.target)
  }

  @Test("critical with an override missing pager")
  func criticalMissingPager() throws {
    let estate = try Self.estate(overrides: [("critical", ["pager", "ops-chat"])])
    let r = RoutingExplanation.explain(alert: Self.alert(severity: "critical", receivers: ["ops-chat"]),
                                       estate: estate, estatePart: .current)
    #expect(r.expected == ["ops-chat", "pager"])
    #expect(r.mismatch == .missing(["pager"]))
    #expect(r.specialCase == nil)
    #expect(r.actual == ["ops-chat"])
    #expect(r.intent.matched)
  }

  @Test("warning with no override has no expectation and no mismatch")
  func warningNoOverride() throws {
    let estate = try Self.estate(overrides: [("critical", ["pager"])])
    let r = RoutingExplanation.explain(alert: Self.alert(severity: "warning", receivers: ["ops-chat"]),
                                       estate: estate, estatePart: .current)
    #expect(r.expected == nil)
    #expect(r.mismatch == nil)
    #expect(r.specialCase == nil)
  }

  @Test("warning with no receivers is noReceivers, ahead of missing")
  func warningNoReceivers() throws {
    let none = RoutingExplanation.explain(alert: Self.alert(severity: "warning", receivers: []), estate: nil,
                                          estatePart: .unavailable(lastGoodAt: nil, message: nil))
    #expect(none.expected == nil)
    #expect(none.mismatch == .noReceivers)
    let estate = try Self.estate(overrides: [("warning", ["ops-chat"])])
    let withOverride = RoutingExplanation.explain(alert: Self.alert(severity: "warning", receivers: []),
                                                  estate: estate, estatePart: .current)
    #expect(withOverride.mismatch == .noReceivers)
  }

  @Test("deadman is the heartbeat special case")
  func deadmanHeartbeat() {
    let r = RoutingExplanation.explain(alert: Self.alert(severity: "deadman", receivers: ["deadman-receiver"]),
                                       estate: nil, estatePart: .current)
    #expect(r.specialCase == .heartbeat)
    #expect(r.intent.matched == false)
    #expect(r.expected == nil)
    #expect(r.mismatch == nil)
  }

  @Test("page with an override is an unknown severity with an expectation")
  func pageUnknownSeverity() throws {
    let estate = try Self.estate(overrides: [("page", ["ops-chat"])])
    let r = RoutingExplanation.explain(alert: Self.alert(severity: "page", receivers: ["ops-chat"]),
                                       estate: estate, estatePart: .current)
    #expect(r.expected == ["ops-chat"])
    #expect(r.mismatch == nil)
    #expect(r.specialCase == .unknownSeverity)
  }

  @Test("An override with no channels expects [] rather than nil")
  func emptyOverride() throws {
    let estate = try Self.estate(overrides: [("critical", [])])
    let r = RoutingExplanation.explain(alert: Self.alert(severity: "critical", receivers: ["ops-chat"]),
                                       estate: estate, estatePart: .current)
    #expect(r.expected == [])
    #expect(r.mismatch == nil)
  }

  @Test("Overrides for the same severity are unioned and deduplicated")
  func unionOfOverrides() throws {
    let estate = try Self.estate(overrides: [("critical", ["pager", "b"]), ("critical", ["pager", "a"]),
                                             ("Critical", ["x"])])
    let r = RoutingExplanation.explain(alert: Self.alert(severity: "critical", receivers: ["a", "b", "pager"]),
                                       estate: estate, estatePart: .current)
    #expect(r.expected == ["a", "b", "pager"])
    #expect(r.mismatch == nil)
  }

  @Test("estatePart is passed through")
  func estatePartPassedThrough() throws {
    let part = PartState.stale(lastGoodAt: Date(timeIntervalSince1970: 1_000), message: "old")
    let r = RoutingExplanation.explain(alert: Self.alert(severity: "critical", receivers: ["x"]),
                                       estate: try Self.estate(overrides: []), estatePart: part)
    #expect(r.expectedPart == part)
  }

  @Test("The taxonomy equals the pinned severity taxonomy")
  func taxonomyPinned() {
    #expect(RoutingTaxonomy.contractVersion == 1)
    #expect(RoutingTaxonomy.severities.map(\.name) == ["critical", "warning", "info"])
    #expect(RoutingTaxonomy.severities[0] == RoutingTaxonomy.Entry(
      name: "critical", response: "immediate human action",
      routing: SeverityRouting(channels: "critical-human + webhook-mirror", repeatInterval: "30m", groupWindow: nil,
                               bypassesQuietHours: true, sendsResolved: true)))
    #expect(RoutingTaxonomy.severities[1] == RoutingTaxonomy.Entry(
      name: "warning", response: "timely investigation",
      routing: SeverityRouting(channels: "non-paging ops", repeatInterval: nil, groupWindow: "15m",
                               bypassesQuietHours: false, sendsResolved: true)))
    #expect(RoutingTaxonomy.severities[2] == RoutingTaxonomy.Entry(
      name: "info", response: "digest-only awareness",
      routing: SeverityRouting(channels: "daily digest 09:00 estate-tz", repeatInterval: nil, groupWindow: nil,
                               bypassesQuietHours: false, sendsResolved: false)))
    #expect(RoutingTaxonomy.webhookMirror == ["critical": .always, "warning": .ifSelected, "info": .never])
    #expect(WebhookMirrorPolicy.ifSelected.rawValue == "if-selected")
    #expect(RoutingTaxonomy.heartbeatSeverity == "deadman")
  }

  @Test("Critical, padded and empty severities are unmatched with every optional field nil")
  func caseSensitiveMatch() {
    for raw in ["Critical", " critical", "critical ", ""] {
      let intent = RoutingTaxonomy.intent(for: raw)
      #expect(intent.matched == false, "\(raw)")
      #expect(intent.response == nil && intent.routing == nil && intent.webhookMirror == nil, "\(raw)")
      #expect(intent.severity == raw)
      #expect(intent.contractVersion == 1)
      #expect(RoutingTaxonomy.specialCase(for: raw) == .unknownSeverity, "\(raw)")
    }
    let matched = RoutingTaxonomy.intent(for: "warning")
    #expect(matched.matched && matched.webhookMirror == .ifSelected)
    #expect(RoutingTaxonomy.specialCase(for: "warning") == nil)
  }
}
