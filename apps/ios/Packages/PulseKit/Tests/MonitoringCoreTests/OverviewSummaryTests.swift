import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("OverviewSummary")
struct OverviewSummaryTests {
  typealias B = OverviewBuilders

  @Test("The empty fixture gives zero counts and an unknown worst status")
  func emptyFixture() throws {
    let snapshot = try B.fixture("empty")
    let stats = OverviewSummary.stats(snapshot)
    #expect(stats.hosts == .zero)
    #expect(stats.services == .zero)
    #expect(stats.firing == SeverityCounts(critical: 0, warning: 0, info: 0))
    #expect(OverviewSummary.worstStatus(snapshot) == .unknown)
    #expect(OverviewSummary.health(snapshot).worst == .unknown)
  }

  @Test("The all-optional fixture's stale coverage and engine stay available, qualified by their part")
  func allOptionalFixture() throws {
    let stats = OverviewSummary.stats(try B.fixture("all-optional"))
    guard case .available(_, _, _, let part) = stats.coverage else {
      Issue.record("coverage \(stats.coverage)")
      return
    }
    #expect(!part.isCurrent)
    guard case .available(_, _, let enginePart) = stats.engine else {
      Issue.record("engine \(stats.engine)")
      return
    }
    #expect(!enginePart.isCurrent)
  }

  @Test("All-optional with no coverage and engine values gives unavailable stats; nil problems become []")
  func allOptionalNulls() throws {
    let nulls = try B.edited("all-optional") { object in
      var coverage = object["coverage"] as? [String: Any] ?? [:]
      coverage["value"] = NSNull()
      object["coverage"] = coverage
      var engine = object["engine"] as? [String: Any] ?? [:]
      engine["value"] = NSNull()
      object["engine"] = engine
    }
    let stats = OverviewSummary.stats(nulls)
    guard case .unavailable(let part, let message) = stats.coverage else {
      Issue.record("coverage \(stats.coverage)")
      return
    }
    #expect(message == nulls.coverage.availability.message ?? OverviewSummary.coverageUnavailableMessage)
    #expect(part == PartState(nulls.coverage.availability))
    #expect(stats.engine == .unavailable(part: PartState(nulls.engine.availability)))

    let noProblems = try B.edited("all-optional") { object in
      object["engine"] = ["availability": ["lastGoodAt": NSNull(), "message": NSNull(),
                                           "source": "victoriametrics-buildinfo", "state": "current"],
                          "value": ["ok": true, "problems": NSNull()]]
    }
    #expect(OverviewSummary.stats(noProblems).engine == .available(ok: true, problems: [], part: .current))
  }

  @Test("Coverage with no value and no message uses the pinned copy")
  func coverageFallbackMessage() {
    let stats = OverviewSummary.stats(B.snapshot())
    #expect(stats.coverage == .unavailable(part: .current, message: "Coverage unavailable."))
  }

  @Test("firingCount counts an unknown-severity alert that stats.firing does not")
  func firingCountIncludesUnknown() throws {
    let snapshot = B.snapshot(alerts: [B.alert("a", severity: "critical"), B.alert("b", severity: "page")])
    #expect(OverviewSummary.firingCount(snapshot) == 2)
    #expect(OverviewSummary.stats(snapshot).firing == SeverityCounts(critical: 1, warning: 0, info: 0))

    let fixture = try B.fixture("unknown-enum-overview-severity")
    let firing = OverviewSummary.stats(fixture).firing
    #expect(OverviewSummary.firingCount(fixture) == fixture.alerts.count)
    #expect(firing.critical + firing.warning + firing.info < OverviewSummary.firingCount(fixture))
  }

  @Test("Counts use effective status: a non-current ok host counts as unknown")
  func effectiveCounts() {
    let stale = HostStatus(
      activeAlerts: [], addresses: [], checks: [], collectionClass: .known(.managedLinux), drilldownId: "host:a",
      grafana: nil, live: nil, name: "a", rollup: .known(.ok), rollupEvidence: B.evidence("ok", state: "stale"),
      services: [B.service("svc:a/x", status: "warning")], status: .known(.ok), statusEvidence: B.evidence("ok"),
      suppressed: nil)
    let stats = OverviewSummary.stats(B.snapshot(hosts: [stale, B.host("b", status: "critical")]))
    #expect(stats.hosts == StatusCounts(ok: 0, warning: 0, critical: 1, unknown: 1, suppressed: 0))
    #expect(stats.services == StatusCounts(ok: 0, warning: 1, critical: 0, unknown: 0, suppressed: 0))
  }

  @Test("worstStatus ranks critical > warning > unknown > ok > suppressed")
  func worst() {
    let hosts = [B.host("a", status: "suppressed"), B.host("b", status: "ok"), B.host("c", status: "warning")]
    #expect(OverviewSummary.worstStatus(B.snapshot(hosts: hosts)) == .warning)
    #expect(OverviewSummary.worstStatus(B.snapshot(hosts: [B.host("a", status: "suppressed")])) == .suppressed)
  }

  @Test("health carries the alert source part")
  func health() {
    let snapshot = B.snapshot(alerts: [B.alert("a")], alertSource: B.source(ok: false, lastSuccess: nil))
    let health = OverviewSummary.health(snapshot)
    #expect(health.firingCount == 1)
    #expect(health.alertsPart == .unavailable(lastGoodAt: nil, message: "down"))
  }

  @Test("StatusCounts.add increments exactly the named bucket")
  func statusCountsAdd() {
    var counts = StatusCounts.zero
    for status in [TargetStatus.ok, .warning, .warning, .critical, .unknown, .suppressed] { counts.add(status) }
    #expect(counts == StatusCounts(ok: 1, warning: 2, critical: 1, unknown: 1, suppressed: 1))
  }
}
