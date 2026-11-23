import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("LaneTree builds the Timeline lane hierarchy in model order")
struct LaneTreeTests {
  typealias B = TimelineBuilders
  typealias O = OverviewBuilders

  @Test("LaneKey is the raw kind, a colon and the id")
  func laneKey() {
    let key = LaneKey(B.ref("host", "host:web01"))
    #expect(key.raw == "host:host:web01")
    #expect(key.description == "host:host:web01")
    #expect(LaneKey(B.ref("service", "svc:web01/nginx")).raw == "service:svc:web01/nginx")
  }

  @Test("Duplicate host and service keys are skipped, first wins")
  func duplicatesSkipped() {
    let overview = O.snapshot(hosts: [
      O.host("web01", status: "ok", services: [O.service("svc:a"), O.service("svc:a", status: "critical")]),
      O.host("web01", status: "critical", services: [O.service("svc:b")]),
      O.host("db01", services: [O.service("svc:b")]),
    ])
    let tree = LaneTree.build(overview: overview, timeline: nil)
    #expect(tree.hosts.map(\.id.raw) == ["host:host:web01", "host:host:db01"])
    #expect(tree.hosts[0].status == .ok)
    #expect(tree.hosts[0].children.map(\.id.raw) == ["service:svc:a"])
    #expect(tree.hosts[0].children[0].status == .ok)
    #expect(tree.hosts[1].children.map(\.id.raw) == ["service:svc:b"])
  }

  @Test("Suppression propagates from the host and from class excluded to services")
  func suppressionPropagates() {
    let suppression = OverviewSuppression(class: "maintenance", rationale: "planned")
    let overview = O.snapshot(hosts: [
      O.host("a", services: [O.service("svc:a/x")], suppressed: suppression),
      O.host("b", collectionClass: "excluded", services: [O.service("svc:b/x")]),
      O.host("c", services: [O.service("svc:c/x", suppressed: suppression), O.service("svc:c/y")]),
    ])
    let tree = LaneTree.build(overview: overview, timeline: nil)
    #expect(tree.hosts.map(\.suppressed) == [true, true, false])
    #expect(tree.hosts[0].children[0].suppressed)
    #expect(tree.hosts[1].children[0].suppressed)
    #expect(tree.hosts[2].children.map(\.suppressed) == [true, false])
  }

  @Test("Unknown and duplicate query ids and ranges are dropped, index order kept")
  func unknownDropped() {
    let overview = O.snapshot(hosts: [O.host("web01")])
    let timeline = B.timeline(targets: [
      B.target("host", "host:web01", queryIds: ["host.load.1m", "future.query", "host.cpu.utilization", "host.load.1m"],
               ranges: ["7d", "30d", "1h", "7d"]),
    ])
    let node = LaneTree.build(overview: overview, timeline: timeline).hosts[0]
    #expect(node.queryIds == [.hostLoad1m, .hostCPUUtilization])
    #expect(node.ranges == [.d7, .h1])
  }

  @Test("Service endpoints are the parented endpoints listed in checkHistory.endpoints, code-unit sorted")
  func serviceEndpoints() {
    let overview = O.snapshot(hosts: [O.host("web01", services: [O.service("svc:web01/nginx")])])
    let parent = B.ref("service", "svc:web01/nginx")
    let timeline = B.timeline(targets: [
      B.target("endpoint", "web01/b", parent: parent),
      B.target("endpoint", "web01/B", parent: parent),
      B.target("endpoint", "web01/a", parent: parent),
      B.target("endpoint", "web01/a", parent: parent),
      B.target("endpoint", "web01/unlisted", parent: parent),
      B.target("endpoint", "other/x", parent: B.ref("service", "svc:other")),
      B.target("endpoint", "web01/host-parent", parent: B.ref("host", "svc:web01/nginx")),
    ], endpoints: ["web01/a", "web01/b", "web01/B", "other/x", "web01/host-parent"])
    let tree = LaneTree.build(overview: overview, timeline: timeline)
    #expect(tree.hosts[0].children[0].endpoints == ["web01/B", "web01/a", "web01/b"])
    #expect(tree.hosts[0].endpoints == [])
  }

  @Test("Domains are deduplicated by endpoint, first wins")
  func domainsDeduped() {
    let timeline = B.timeline(domains: [
      TimelineDomain(domain: "example.com", endpoint: "dns:example.com"),
      TimelineDomain(domain: "example.org", endpoint: "dns:example.org"),
      TimelineDomain(domain: "example.com (again)", endpoint: "dns:example.com"),
    ])
    let tree = LaneTree.build(overview: O.snapshot(), timeline: timeline)
    #expect(tree.domains.map(\.domain) == ["example.com", "example.org"])
  }

  @Test("With no timeline index, query ids, ranges, endpoints and domains are empty")
  func noTimeline() throws {
    let tree = LaneTree.build(overview: try O.fixture("typical"), timeline: nil)
    #expect(!tree.hosts.isEmpty)
    #expect(tree.domains.isEmpty)
    for node in tree.hosts + tree.hosts.flatMap(\.children) {
      #expect(node.queryIds.isEmpty && node.ranges.isEmpty && node.endpoints.isEmpty, "\(node.id)")
    }
  }

  @Test("Status is the effective status of the host rollup and the service evidence")
  func status() {
    let overview = O.snapshot(hosts: [
      O.host("web01", status: "ok", rollup: "critical", services: [O.service("svc:x", status: "warning")]),
    ])
    let host = LaneTree.build(overview: overview, timeline: nil).hosts[0]
    #expect(host.status == .critical)
    #expect(host.children[0].status == .warning)
  }

  @Test("node(for:), index() and destination map hosts and services")
  func lookupAndDestination() throws {
    let tree = B.tree()
    let host = try #require(tree.node(for: B.ref("host", "host:web01")))
    let service = try #require(tree.node(for: B.ref("service", "svc:web01/nginx")))
    #expect(tree.node(for: B.ref("endpoint", "host:web01")) == nil)
    #expect(tree.node(for: B.ref("future", "host:web01")) == nil)
    #expect(tree.node(for: B.ref("host", "host:absent")) == nil)
    #expect(tree.index().count == 3)
    #expect(LaneTree.destination(host) == TargetKey(kind: .host, id: "host:web01"))
    #expect(LaneTree.destination(service) == TargetKey(kind: .service, id: "svc:web01/nginx"))
    #expect(service.hostName == "web01")
    #expect(host.hostName == nil)
  }
}
