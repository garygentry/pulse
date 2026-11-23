import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("TargetFacts")
struct TargetFactsTests {
  @Test("capture returns nil when neither value has the key")
  func absent() throws {
    let overview = try OverviewBuilders.fixture("typical")
    let estate = try EstateBuilders.fixture("typical")
    #expect(TargetFacts.capture(TargetKey(kind: .host, id: "host:absent01"), overview: overview, estate: estate) == nil)
    #expect(TargetFacts.capture(TargetKey(kind: .service, id: "host:host-001.example.net"), overview: overview,
                                estate: nil) == nil)
    #expect(TargetFacts.capture(TargetKey(kind: .host, id: "host:web01"), overview: nil, estate: nil) == nil)
  }

  @Test("capture keeps overview and estate rows; the name prefers the overview")
  func capturesBoth() throws {
    let overview = OverviewBuilders.snapshot(hosts: [
      OverviewBuilders.host("web01", services: [OverviewBuilders.service("svc:web01/nginx")]),
    ])
    let estate = try DetailBuilders.estate(
      hosts: [DetailBuilders.estateHost("web01-declared", id: "host:web01")],
      services: [DetailBuilders.estateService("svc:web01/nginx", host: "web01")])
    let host = try #require(TargetFacts.capture(TargetKey(kind: .host, id: "host:web01"), overview: overview,
                                                estate: estate))
    #expect(host.name == "web01")
    #expect(host.overviewHost?.drilldownId == "host:web01")
    #expect(host.estateHost?.name == "web01-declared")
    #expect(host.overviewService == nil && host.estateService == nil)
    let service = try #require(TargetFacts.capture(TargetKey(kind: .service, id: "svc:web01/nginx"),
                                                   overview: overview, estate: estate))
    #expect(service.overviewService?.drilldownId == "svc:web01/nginx")
    #expect(service.estateService?.host == "web01")
    let estateOnly = try #require(TargetFacts.capture(TargetKey(kind: .host, id: "host:web01"), overview: nil,
                                                      estate: estate))
    #expect(estateOnly.name == "web01-declared")
    #expect(estateOnly.overviewHost == nil)
  }

  @Test("allKeys lists overview order then estate-only entries, each once")
  func allKeys() throws {
    let overview = OverviewBuilders.snapshot(hosts: [
      OverviewBuilders.host("web01", services: [OverviewBuilders.service("svc:web01/nginx")]),
      OverviewBuilders.host("db01"),
    ])
    let estate = try DetailBuilders.estate(
      hosts: [DetailBuilders.estateHost("nas01"), DetailBuilders.estateHost("web01")],
      services: [DetailBuilders.estateService("svc:nas01/smb", host: "nas01"),
                 DetailBuilders.estateService("svc:web01/nginx", host: "web01")])
    let keys = TargetFacts.allKeys(overview: overview, estate: estate).map(\.description)
    #expect(keys == ["host:host:web01", "service:svc:web01/nginx", "host:host:db01", "host:host:nas01",
                     "service:svc:nas01/smb"])
    #expect(TargetFacts.allKeys(overview: nil, estate: nil).isEmpty)
  }

  @Test("allKeys over fixtures captures every key")
  func everyKeyCaptures() throws {
    let overview = try OverviewBuilders.fixture("typical")
    let estate = try EstateBuilders.fixture("typical")
    let keys = TargetFacts.allKeys(overview: overview, estate: estate)
    #expect(!keys.isEmpty)
    for key in keys {
      #expect(TargetFacts.capture(key, overview: overview, estate: estate) != nil, "\(key)")
    }
  }
}
