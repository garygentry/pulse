import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("ScrapeHealth")
struct ScrapeHealthTests {
  static func comparison(_ id: String, target: String, job: String?, state: String, health: String?)
    -> DeclaredScrapeComparison {
    DeclaredScrapeComparison(drilldownId: id, health: health.map(OpenEnum.init(rawValue:)), job: job, message: "m",
                             scrapeTarget: target, state: OpenEnum(rawValue: state))
  }

  @Test("Typical: matched up is ok, an undiscovered target and a missing row are not discovered")
  func typical() throws {
    let payload = try EstateBuilders.fixture("typical")
    let first = ScrapeHealth.rows(host: payload.estate.hosts[0], payload: payload)
    #expect(first.map(\.id) == ["managed-linux:192.0.2.1:9100:0", "managed-linux-command-exporter:192.0.2.1:9105:1"])
    #expect(first.map(\.status) == [.ok, .unknown])
    #expect(first.map(\.labelKey) == [.up, .notDiscovered])
    let second = ScrapeHealth.rows(host: payload.estate.hosts[1], payload: payload)
    #expect(second.map(\.labelKey) == [.notDiscovered])
    #expect(second.map(\.status) == [.unknown])
  }

  @Test("Never ok when the comparison is not current or absent", arguments: ["stale", "unavailable", "bogus"])
  func notCurrent(_ state: String) throws {
    let target = ScrapeTarget(instance: "192.0.2.1:9100", job: "managed-linux")
    let host = DetailBuilders.estateHost("web01", scrapeTargets: [target])
    let rows = [Self.comparison(host.drilldownId, target: target.instance, job: target.job, state: "matched",
                                health: "up")]
    let payload = try DetailBuilders.estate(hosts: [host], comparisons: rows, comparisonState: state)
    let result = ScrapeHealth.rows(host: host, payload: payload)
    #expect(result.map(\.status) == [.unknown])
    #expect(result.map(\.labelKey) == [.unknown])
    let absent = try DetailBuilders.estate(hosts: [host], comparisons: nil)
    #expect(ScrapeHealth.rows(host: host, payload: absent).map(\.labelKey) == [.unknown])
  }

  @Test("Down is critical; unknown health is unknown; a nil job matches; another host's row does not")
  func matchRules() throws {
    let a = ScrapeTarget(instance: "a:1", job: "j")
    let b = ScrapeTarget(instance: "b:1", job: "j")
    let c = ScrapeTarget(instance: "c:1", job: "j")
    let d = ScrapeTarget(instance: "d:1", job: "j")
    let host = DetailBuilders.estateHost("web01", scrapeTargets: [a, b, c, d])
    let rows = [
      Self.comparison(host.drilldownId, target: "a:1", job: "j", state: "matched", health: "down"),
      Self.comparison(host.drilldownId, target: "b:1", job: nil, state: "matched", health: "up"),
      Self.comparison(host.drilldownId, target: "c:1", job: "j", state: "matched", health: "future"),
      Self.comparison("host:other", target: "d:1", job: "j", state: "matched", health: "up"),
      Self.comparison(host.drilldownId, target: "d:1", job: "other-job", state: "matched", health: "up"),
    ]
    let payload = try DetailBuilders.estate(hosts: [host], comparisons: rows)
    let result = ScrapeHealth.rows(host: host, payload: payload)
    #expect(result.map(\.status) == [.critical, .ok, .unknown, .unknown])
    #expect(result.map(\.labelKey) == [.down, .up, .unknown, .notDiscovered])
  }

  @Test("No scrape targets gives no rows")
  func empty() throws {
    let payload = try EstateBuilders.fixture("typical")
    #expect(ScrapeHealth.rows(host: payload.estate.hosts[4], payload: payload).isEmpty)
  }
}
