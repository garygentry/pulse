import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("InventoryTree")
struct InventoryTreeTests {
  @Test("Groups follow the class order, with unknown classes last as generic groups")
  func groupOrder() throws {
    let typical = InventoryTree.model(try EstateBuilders.fixture("typical"), search: "")
    #expect(typical.groups.map(\.id) == ["group:managed-linux", "group:hypervisor-api", "group:nas-api",
                                         "group:probe-only", "group:excluded"])
    // The unknown-enum-collection-class fixture carries its unknown value on a coverage entry only; give two hosts
    // that raw value (and a third a second unknown value) so the tree has to place them.
    let payload = try EstateBuilders.edited("unknown-enum-collection-class") { object in
      EstateBuilders.editEstate(&object, "hosts", at: 3) { $0["collectionClass"] = "future-value" }
      EstateBuilders.editEstate(&object, "hosts", at: 0) { $0["collectionClass"] = "other-future" }
      EstateBuilders.editEstate(&object, "hosts", at: 1) { $0["collectionClass"] = "future-value" }
    }
    let model = InventoryTree.model(payload, search: "")
    #expect(model.groups.map(\.id) == ["group:nas-api", "group:excluded", "group:other-future",
                                       "group:future-value"])
    let last = try #require(model.groups.last)
    #expect(last.collectionClass == .unknown("future-value"))
    #expect(last.hosts.map(\.host.name) == ["host-002.example.net", "host-004.example.net"])
    #expect(model.visibleHosts == 5)
  }

  @Test("Hosts and services sort by name in code-unit order")
  func codeUnitOrder() throws {
    let payload = try EstateBuilders.edited { object in
      // All managed-linux: names whose code-unit order differs from a collator's.
      EstateBuilders.editEstate(&object, "hosts", at: 0) { $0["name"] = "b-host" }
      for (index, name) in [(1, "B-host"), (2, "a-host"), (3, "host10"), (4, "host2")] {
        EstateBuilders.editEstate(&object, "hosts", at: index) {
          $0["name"] = name
          $0["collectionClass"] = "managed-linux"
          $0["detail"] = ["cadvisor": false, "commandSignals": [Any](), "deliveryForm": "systemd",
                          "exporterPorts": [Int](), "heartbeat": false]
        }
      }
      for (index, name) in [(0, "zeta"), (1, "Alpha")] {
        EstateBuilders.editEstate(&object, "services", at: index) { $0["name"] = name; $0["host"] = "b-host" }
      }
    }
    let rows = InventoryTree.rows(payload, search: "")
    #expect(rows.map(\.host.name) == ["B-host", "a-host", "b-host", "host10", "host2"])
    let bHost = try #require(rows.first { $0.host.name == "b-host" })
    #expect(bHost.services.map(\.service.name) == ["Alpha", "zeta"])
  }

  @Test("Coverage precedence is suppressed, then gap, then covered, then unknown")
  func coveragePrecedence() throws {
    let payload = try EstateBuilders.edited { object in
      EstateBuilders.setCoverage(
        &object,
        covered: [("host", "host-001.example.net"), ("host", "host-002.example.net"),
                  ("host", "host-003.example.net"), ("service", "host-001.example.net/svc-001")],
        gaps: [("host", "host-001.example.net"), ("host", "host-002.example.net"),
               ("service", "host-001.example.net/svc-002")],
        suppressed: [("host", "host-001.example.net")])
    }
    let rows = InventoryTree.rows(payload, search: "")
    let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.host.name, $0) })
    #expect(byName["host-001.example.net"]?.coverage == .suppressed)
    #expect(byName["host-002.example.net"]?.coverage == .gap)
    #expect(byName["host-003.example.net"]?.coverage == .covered)
    #expect(byName["host-004.example.net"]?.coverage == .unknown)
    #expect(byName["host-002.example.net"]?.status == .warning)
    #expect(byName["host-003.example.net"]?.status == .ok)
    let services = byName["host-001.example.net"]?.services ?? []
    #expect(services.map(\.coverage) == [.covered, .gap])
  }

  @Test("Stale coverage downgrades only ok to unknown")
  func staleDowngradesOnlyOk() throws {
    let payload = try EstateBuilders.edited { object in
      EstateBuilders.setCoverage(&object, state: "stale",
                                 covered: [("host", "host-001.example.net")],
                                 gaps: [("host", "host-002.example.net")],
                                 suppressed: [("host", "host-003.example.net")])
    }
    let rows = InventoryTree.rows(payload, search: "")
    let byName = Dictionary(uniqueKeysWithValues: rows.map { ($0.host.name, $0) })
    #expect(byName["host-001.example.net"]?.status == .unknown)
    #expect(byName["host-001.example.net"]?.coverage == .covered)
    #expect(byName["host-002.example.net"]?.status == .warning)
    #expect(byName["host-003.example.net"]?.status == .suppressed)
    #expect(InventoryTree.staleness(payload.coverage) == .stale)
    #expect(InventoryTree.label(.covered, staleness: .stale) == .staleCoverage)
    #expect(InventoryTree.label(.covered, staleness: .unavailable) == .noCoverage)
    #expect(InventoryTree.label(.covered, staleness: .notConfigured) == .coverageOff)
    #expect(InventoryTree.label(.gap, staleness: .stale) == .gap)
    #expect(InventoryTree.label(.covered, staleness: nil) == .covered)
  }

  @Test("Coverage staleness: nil when current or absent, unavailable for an unknown state")
  func staleness() throws {
    let current = try EstateBuilders.edited { EstateBuilders.setCoverage(&$0) }
    #expect(InventoryTree.staleness(current.coverage) == nil)
    let absent = try EstateBuilders.edited { EstateBuilders.setCoverage(&$0, state: "stale", present: false) }
    #expect(InventoryTree.staleness(absent.coverage) == nil)
    let future = try EstateBuilders.edited { EstateBuilders.setCoverage(&$0, state: "future-state") }
    #expect(InventoryTree.staleness(future.coverage) == .unavailable)
  }

  @Test("An absent coverage value makes every entity unknown")
  func absentCoverageUnknown() throws {
    let payload = try EstateBuilders.edited { EstateBuilders.setCoverage(&$0, state: "unavailable", present: false) }
    let model = InventoryTree.model(payload, search: "")
    let rows = model.groups.flatMap(\.hosts)
    #expect(!rows.isEmpty)
    #expect(rows.allSatisfy { $0.coverage == .unknown && $0.status == .unknown })
    let services = rows.flatMap(\.services)
    #expect(services.allSatisfy { $0.coverage == .unknown && $0.status == .unknown })
    #expect(model.coveragePart == .unavailable(lastGoodAt: "2026-01-01T00:00:00.000Z".date, message: nil))
  }

  @Test("A host or service with no live row reads unknown, never ok")
  func noLiveRowUnknown() throws {
    let payload = try EstateBuilders.edited { $0["liveTargets"] = [Any]() }
    let rows = InventoryTree.rows(payload, search: "")
    for row in rows where row.host.suppressed == nil {
      #expect(row.live.status == .unknown)
      #expect(row.live.staleNote == .notConfigured)
    }
    #expect(rows.flatMap(\.services).allSatisfy { $0.live.status == .unknown || $0.live.status == .suppressed })
  }

  @Test("Live badge: health mapping, non-current availability, suppression, first row wins")
  func liveBadge() throws {
    let payload = try EstateBuilders.edited { object in
      var live = object["liveTargets"] as? [[String: Any]] ?? []
      // A duplicate later row for host-002 must not win.
      var duplicate = live[1]
      duplicate["state"] = "unhealthy"
      live.append(duplicate)
      // host-003 stale.
      var availability = live[2]["availability"] as? [String: Any] ?? [:]
      availability["state"] = "stale"
      live[2]["availability"] = availability
      object["liveTargets"] = live
    }
    let byName = Dictionary(uniqueKeysWithValues: InventoryTree.rows(payload, search: "").map { ($0.host.name, $0) })
    #expect(byName["host-001.example.net"]?.live == EstateLiveStatus(status: .critical, staleNote: nil))
    #expect(byName["host-002.example.net"]?.live == EstateLiveStatus(status: .ok, staleNote: nil))
    #expect(byName["host-003.example.net"]?.live == EstateLiveStatus(status: .unknown, staleNote: .stale))
    #expect(byName["host-004.example.net"]?.live == EstateLiveStatus(status: .unknown, staleNote: nil))
    #expect(byName["host-005.example.net"]?.live == EstateLiveStatus(status: .suppressed, staleNote: nil))
  }

  @Test("Services whose host is not declared are listed as orphans")
  func orphans() throws {
    let payload = try EstateBuilders.edited { object in
      EstateBuilders.editEstate(&object, "services", at: 2) { $0["host"] = "ghost.example.net" }
    }
    let model = InventoryTree.model(payload, search: "")
    #expect(model.orphans.map(\.name) == ["svc-003"])
    #expect(!model.groups.flatMap(\.hosts).flatMap(\.services).contains { $0.service.name == "svc-003" })
    let searched = InventoryTree.model(payload, search: "svc-001")
    #expect(searched.orphans.isEmpty)
    #expect(InventoryTree.model(payload, search: "svc-003").orphans.map(\.name) == ["svc-003"])
  }

  @Test("The empty fixture gives no groups and an empty content state")
  func emptyFixture() throws {
    let model = InventoryTree.model(try EstateBuilders.fixture("empty"), search: "")
    #expect(model.groups.isEmpty)
    #expect(model.totalHosts == 0 && model.visibleHosts == 0)
    let state = ContentState.decide(hasValue: true, totalCount: model.totalHosts, visibleCount: model.visibleHosts,
                                    activeFilterCount: 0, part: .current, reason: .noInventory)
    #expect(state == .empty(.noInventory))
  }

  @Test("A search filters the tree and counts visible hosts")
  func searchFilters() throws {
    let payload = try EstateBuilders.fixture("typical")
    let model = InventoryTree.model(payload, search: "host-004")
    #expect(model.totalHosts == 5)
    #expect(model.visibleHosts == 1)
    #expect(model.groups.map(\.id) == ["group:probe-only"])
    #expect(model.groups.first?.hosts.first?.matchedSelf == true)
  }
}
