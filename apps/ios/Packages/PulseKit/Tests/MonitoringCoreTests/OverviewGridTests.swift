import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("OverviewGrid")
struct OverviewGridTests {
  typealias B = OverviewBuilders

  struct ModePair: Sendable, CustomTestStringConvertible {
    let groupBy: GroupMode
    let sortBy: SortMode
    var testDescription: String { "groupBy=\(groupBy.rawValue),sortBy=\(sortBy.rawValue)" }
  }

  nonisolated static let pairs: [ModePair] = GroupMode.allCases.flatMap { g in
    SortMode.allCases.map { ModePair(groupBy: g, sortBy: $0) }
  }

  @Test("Every mode pair groups every typical host exactly once", arguments: pairs)
  func everyPair(_ pair: ModePair) throws {
    let snapshot = try B.fixture("typical")
    let groups = OverviewGrid.groups(snapshot, groupBy: pair.groupBy, sortBy: pair.sortBy)
    #expect(!groups.isEmpty)
    let ids = groups.flatMap { $0.hosts.map(\.id) }
    #expect(ids.sorted() == snapshot.hosts.map(\.drilldownId).sorted())
    #expect(Set(groups.map(\.id)).count == groups.count)
  }

  @Test("Services stay in server order under every sort", arguments: pairs)
  func servicesServerOrder(_ pair: ModePair) {
    let services = [B.service("svc:web01/zeta", status: "ok"), B.service("svc:web01/alpha", status: "critical"),
                    B.service("svc:web01/mid", status: "warning")]
    let snapshot = B.snapshot(hosts: [B.host("web01", services: services), B.host("web02")])
    let groups = OverviewGrid.groups(snapshot, groupBy: pair.groupBy, sortBy: pair.sortBy)
    let row = groups.flatMap(\.hosts).first { $0.id == "host:web01" }
    #expect(row?.services.map(\.id) == services.map(\.drilldownId))
    #expect(row?.services.map(\.status) == [.ok, .critical, .warning])
  }

  @Test("The excluded class group sorts last")
  func excludedLast() {
    let hosts = [B.host("a", collectionClass: "excluded"), B.host("b", collectionClass: "probe-only"),
                 B.host("c", collectionClass: "edge-router"), B.host("d", collectionClass: "hypervisor-api")]
    let groups = OverviewGrid.groups(B.snapshot(hosts: hosts), groupBy: .class, sortBy: .name)
    #expect(groups.map(\.id) == ["class:edge-router", "class:hypervisor-api", "class:probe-only", "class:excluded"])
    #expect(groups.first?.label == .collectionClass(.unknown("edge-router")))
  }

  @Test("Duplicate (name, drilldownId) hosts keep server order", arguments: pairs)
  func duplicatesKeepServerOrder(_ pair: ModePair) {
    let first = B.host("web01", id: "host:dup", services: [B.service("svc:first")])
    let second = B.host("web01", id: "host:dup", services: [B.service("svc:second")])
    let third = B.host("web01", id: "host:dup", services: [B.service("svc:third")])
    let groups = OverviewGrid.groups(B.snapshot(hosts: [first, second, third]),
                                     groupBy: pair.groupBy, sortBy: pair.sortBy)
    let order = groups.flatMap(\.hosts).compactMap { $0.services.first?.id }
    #expect(order == ["svc:first", "svc:second", "svc:third"])
  }

  @Test("Status grouping with name sort orders worst group first and names numerically")
  func statusByNameExample() {
    let hosts = [B.host("web10", status: "critical"), B.host("web2", status: "critical"),
                 B.host("nas01", status: "ok")]
    let groups = OverviewGrid.groups(B.snapshot(hosts: hosts), groupBy: .status, sortBy: .name)
    #expect(groups.map(\.id) == ["status:critical", "status:ok"])
    #expect(groups.map { $0.hosts.map(\.host.name) } == [["web2", "web10"], ["nas01"]])
    #expect(groups.first?.label == .status(.critical))
  }

  @Test("Status sort puts suppressed after ok")
  func statusSort() {
    let hosts = [B.host("a", status: "suppressed"), B.host("b", status: "ok"), B.host("c", status: "unknown"),
                 B.host("d", status: "critical")]
    let groups = OverviewGrid.groups(B.snapshot(hosts: hosts), groupBy: .class, sortBy: .status)
    #expect(groups.first?.hosts.map(\.host.name) == ["d", "c", "b", "a"])
  }

  @Test("Name grouping gives one group per host labelled with its name")
  func nameGroups() {
    let groups = OverviewGrid.groups(B.snapshot(hosts: [B.host("b"), B.host("a")]), groupBy: .name, sortBy: .name)
    #expect(groups.map(\.id) == ["name:host:a", "name:host:b"])
    #expect(groups.map(\.label) == [.name("a"), .name("b")])
  }

  @Test("No hosts give no groups")
  func empty() {
    #expect(OverviewGrid.groups(B.snapshot(), groupBy: .class, sortBy: .class).isEmpty)
  }

  @Test("statusRank follows sortOrder")
  func ranks() {
    for (index, status) in OverviewGrid.sortOrder.enumerated() {
      #expect(OverviewGrid.statusRank(status) == index)
    }
    #expect(Set(OverviewGrid.sortOrder).count == 5)
  }

  @Test("rollupReason counts unsuppressed services carrying the raw roll-up status")
  func rollupReason() {
    let host = B.host("web01", status: "ok", rollup: "critical", services: [
      B.service("svc:a", status: "critical"), B.service("svc:b", status: "ok"),
      B.service("svc:c", status: "critical", suppressed: OverviewSuppression(class: "maintenance", rationale: "x")),
    ])
    #expect(OverviewGrid.rollupReason(host) == RollupReason(contributing: 1, total: 3, status: .critical))
  }

  @Test("rollupReason is nil for suppressed hosts, ok or suppressed roll-ups, equal statuses and no contributors")
  func rollupReasonNil() {
    let suppression = OverviewSuppression(class: "maintenance", rationale: "planned")
    let services = [B.service("svc:a", status: "critical")]
    #expect(OverviewGrid.rollupReason(B.host("a", status: "ok", rollup: "critical", services: services,
                                             suppressed: suppression)) == nil)
    #expect(OverviewGrid.rollupReason(B.host("a", status: "warning", rollup: "ok", services: services)) == nil)
    #expect(OverviewGrid.rollupReason(B.host("a", status: "warning", rollup: "suppressed", services: services)) == nil)
    #expect(OverviewGrid.rollupReason(B.host("a", status: "critical", rollup: "critical", services: services)) == nil)
    #expect(OverviewGrid.rollupReason(B.host("a", status: "ok", rollup: "warning", services: services)) == nil)
  }

  @Test("rollupReason resolves an unknown raw roll-up to unknown")
  func rollupReasonUnknown() {
    let host = B.host("a", status: "ok", rollup: "degraded", services: [B.service("svc:a", status: "degraded")])
    #expect(OverviewGrid.rollupReason(host) == RollupReason(contributing: 1, total: 1, status: .unknown))
  }
}
