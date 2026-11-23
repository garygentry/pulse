import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

@MainActor
@Suite("Overview screen")
struct OverviewScreenTests {
  // MARK: Grid memo

  @Test("the grid memo recomputes only when the snapshot or layout changes")
  func memoRecomputesOnKeyChange() throws {
    let typical = try TestPayloads.overview()
    let empty = try TestPayloads.overview("empty")
    let memo = DerivationMemo<OverviewGridKey, [OverviewGroup]>()
    var computed = 0
    func groups(_ snapshot: OverviewSnapshotV2, _ groupBy: GroupMode, _ sortBy: SortMode) -> [OverviewGroup] {
      memo.value(for: OverviewGridKey(snapshot, groupBy, sortBy)) {
        computed += 1
        return OverviewGrid.groups(snapshot, groupBy: groupBy, sortBy: sortBy)
      }
    }
    let first = groups(typical, .class, .status)
    _ = groups(typical, .class, .status)
    #expect(computed == 1)
    let again = groups(typical, .status, .status)
    #expect(computed == 2)
    _ = groups(typical, .status, .name)
    #expect(computed == 3)
    _ = groups(empty, .status, .name)
    #expect(computed == 4)
    #expect(!first.isEmpty && !again.isEmpty)
  }

  @Test("the grid view's group helper goes through the memo")
  func gridHelperUsesMemo() throws {
    let typical = try TestPayloads.overview()
    let memo = DerivationMemo<OverviewGridKey, [OverviewGroup]>()
    let layout = ViewPreferences.Overview.defaults
    let a = OverviewGridView.groups(typical, layout: layout, memo: memo)
    let b = OverviewGridView.groups(typical, layout: layout, memo: memo)
    #expect(a == b)
    #expect(a == OverviewGrid.groups(typical, groupBy: layout.groupBy, sortBy: layout.sortBy))
  }

  @Test("reconcile keeps ids from every grouping mode")
  func allGroupIDsCoverEveryMode() throws {
    let typical = try TestPayloads.overview()
    let ids = OverviewGridView.allGroupIDs(typical)
    #expect(ids.contains { $0.hasPrefix("class:") })
    #expect(ids.contains { $0.hasPrefix("status:") })
    #expect(ids.contains { $0.hasPrefix("name:") })
    let empty = try TestPayloads.overview("empty")
    #expect(OverviewGridView.allGroupIDs(empty).isEmpty)
  }

  // MARK: VoiceOver labels

  /// The `a11yLabels` copy cases: per overview fixture, `{hosts: {id: {cell, rollupReason}}, services: {id: text}}`.
  static func a11yCases() throws -> [(scenario: String, hosts: [String: [String: Any]], services: [String: String])] {
    let url = try #require(Bundle.module.url(forResource: "web-monitoring-copy", withExtension: "json"))
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let cases = try #require((json["cases"] as? [String: Any])?["a11yLabels"] as? [[String: Any]])
    return try cases.map { item in
      let input = try #require(item["input"] as? [String: Any])
      let scenario = try #require(input["scenario"] as? String)
      let expected = try #require(item["expected"] as? [String: Any])
      let hosts = try #require(expected["hosts"] as? [String: [String: Any]])
      let services = try #require(expected["services"] as? [String: String])
      return (scenario, hosts, services)
    }
  }

  @Test("cell, roll-up reason and service labels match the web")
  func a11yLabelsMatchTheWeb() throws {
    let cases = try Self.a11yCases()
    #expect(cases.count >= 6)
    for item in cases {
      let snapshot = try TestPayloads.overview(item.scenario)
      #expect(snapshot.hosts.count == item.hosts.count, "\(item.scenario)")
      for host in snapshot.hosts {
        let expected = try #require(item.hosts[host.drilldownId], "\(item.scenario) \(host.drilldownId)")
        // The web prints `undefined` for a status it does not know; the app reads it as unknown.
        let cell = try #require(expected["cell"] as? String).replacingOccurrences(of: ", undefined", with: ", unknown")
        #expect(MonitoringA11y.cellLabel(host) == cell, "\(item.scenario) \(host.drilldownId)")
        #expect(MonitoringA11y.rollupReason(host) == expected["rollupReason"] as? String,
                "\(item.scenario) \(host.drilldownId)")
        for service in host.services {
          let text = try #require(item.services[service.drilldownId])
          #expect(MonitoringA11y.serviceLabel(service) == text, "\(item.scenario) \(service.drilldownId)")
        }
      }
    }
  }

  @Test("the typical fixture gives the documented label forms")
  func a11yLabelExamples() throws {
    let snapshot = try TestPayloads.overview()
    let host = try #require(snapshot.hosts.first { $0.name == "host-001.example.net" })
    #expect(MonitoringA11y.cellLabel(host) == "Host host-001.example.net, warning — 1 of 2 services warning")
    #expect(MonitoringA11y.rollupReason(host) == "1 of 2 services warning")
    #expect(MonitoringA11y.statusWord(.known(.ok)) == "OK")
    #expect(MonitoringA11y.statusWord(.unknown("future-value")) == "unknown")
  }

  // MARK: Presentation helpers

  @Test("only a live connection lets alert evidence count as current")
  func liveness() {
    #expect(OverviewScreen.isLive(.live(lastHeard: Date(timeIntervalSince1970: 0))))
    #expect(!OverviewScreen.isLive(nil))
  }

  @Test("the announcer observes the firing count and the worst status")
  func announcerObservation() throws {
    let snapshot = try TestPayloads.overview()
    let observation = OverviewScreen.observation(snapshot)
    #expect(observation.firingCount == snapshot.alerts.count)
    #expect(observation.worst == .target(OverviewSummary.worstStatus(snapshot)))
    let empty = OverviewScreen.observation(try TestPayloads.overview("empty"))
    #expect(empty.firingCount == 0)
    #expect(empty.worst == .target(.unknown))
  }

  @Test("the engine card reads OK or degraded only when current")
  func enginePresentation() {
    let stale = PartState.stale(lastGoodAt: nil, message: nil)
    #expect(StatHeader.enginePresentation(.available(ok: true, problems: [], part: .current)).status == .ok)
    #expect(StatHeader.enginePresentation(.available(ok: false, problems: ["x"], part: .current)).status == .warning)
    #expect(StatHeader.enginePresentation(.available(ok: true, problems: [], part: stale)).status == .unknown)
    let notConfigured = StatHeader.enginePresentation(.unavailable(part: .notConfigured))
    #expect(String(localized: notConfigured.label) == "Engine not configured")
    let unavailable = StatHeader.enginePresentation(.unavailable(part: .unavailable(lastGoodAt: nil, message: nil)))
    #expect(String(localized: unavailable.label) == "Engine unavailable")
  }

  @Test("a retained stat carries its qualifier")
  func statQualifier() {
    let clock = EstateClock.utc
    #expect(StatHeader.qualifier(.current, clock: clock) == nil)
    #expect(StatHeader.qualifier(.stale(lastGoodAt: nil, message: nil), clock: clock)
      == "Stale — Last good time unavailable")
    let date = Date(timeIntervalSince1970: 0)
    let text = StatHeader.qualifier(.unavailable(lastGoodAt: date, message: nil), clock: clock)
    #expect(text == "Not current — Last good " + clock.format(date))
  }

  @Test("a blank rationale shows the no-rationale copy")
  func rationale() {
    #expect(SuppressionNote.showsNoRationale(""))
    #expect(SuppressionNote.showsNoRationale("  "))
    #expect(!SuppressionNote.showsNoRationale("Planned maintenance window."))
  }

  @Test("group and sort options use the web labels")
  func modeLabels() {
    #expect(GroupMode.allCases.map { String(localized: GroupControls.label($0.rawValue)) } == ["Class", "Status", "Name"])
  }

  @Test("the firing strip row label reads name, severity, start and target")
  func firingRowLabel() throws {
    let snapshot = try TestPayloads.overview()
    let alert = try #require(snapshot.alerts.first)
    let label = FiringStripRow.accessibilityLabel(alert, clock: .utc)
    #expect(label.hasPrefix(alert.name.isEmpty ? "Unnamed alert" : alert.name))
    #expect(label.hasSuffix(alert.target?.id ?? "No target"))
  }

  // MARK: Registration

  @Test("install registers the Overview section with OverviewRoot")
  func installRegistersOverview() {
    let sections = SectionRegistry()
    let routes = RouteRegistry()
    let store = ConnectionStore()
    let router = Router(store: store, routes: routes)
    _ = MonitoringModule.install(store: store, sections: sections, routes: routes, router: router)
    #expect(sections.isRegistered(.overview))
    #expect(String(describing: type(of: MonitoringModule.overviewRoot())).contains("OverviewRoot"))
  }
}
