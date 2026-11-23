import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("ChartSpecs lists only the charts the index offers, in display order")
struct ChartSpecsTests {
  typealias B = TimelineBuilders
  static let allHost = ["estate.liveness", "host.load.1m", "host.disk.utilization", "host.memory.utilization",
                        "host.cpu.utilization"]

  @Test("The documented example yields exactly CPU and liveness")
  func example() {
    let timeline = B.timeline(targets: [B.target("host", "host:web01",
      queryIds: ["host.cpu.utilization", "estate.liveness", "engine.disk-usage", "future.query"])])
    let specs = ChartSpecs.forTarget(TargetKey(kind: .host, id: "host:web01"), timeline: timeline)
    #expect(specs.map(\.id) == ["target:host.cpu.utilization:host:web01", "target:estate.liveness:host:web01"])
    #expect(specs.allSatisfy { $0.defaultRange == nil })
  }

  @Test("Host order is CPU, memory, disk, load, liveness whatever the index order")
  func hostOrder() {
    let timeline = B.timeline(targets: [B.target("host", "host:web01", queryIds: Self.allHost, ranges: ["1h", "x"])])
    let specs = ChartSpecs.forTarget(TargetKey(kind: .host, id: "host:web01"), timeline: timeline)
    #expect(specs.map(\.failureKey) == ["host.cpu.utilization", "host.memory.utilization", "host.disk.utilization",
                                        "host.load.1m", "estate.liveness"])
    #expect(specs.allSatisfy { $0.offeredRanges == [.h1] })
  }

  @Test("Service: deep health, backup age, then child endpoint latency code-unit sorted")
  func serviceOrder() {
    let service = B.ref("service", "svc:web01/nginx")
    let timeline = B.timeline(targets: [
      B.target("service", "svc:web01/nginx", queryIds: ["service.backup-age", "service.deep-health", "host.load.1m"]),
      B.target("endpoint", "web01/z", parent: service, queryIds: ["endpoint.check.latency"]),
      B.target("endpoint", "Web01/b", parent: service, queryIds: ["endpoint.check.latency"]),
      B.target("endpoint", "web01/a", parent: service, queryIds: ["estate.liveness"]),
      B.target("endpoint", "other/x", parent: B.ref("service", "svc:other"), queryIds: ["endpoint.check.latency"]),
    ])
    let specs = ChartSpecs.forTarget(TargetKey(kind: .service, id: "svc:web01/nginx"), timeline: timeline)
    #expect(specs.map(\.id) == [
      "target:service.deep-health:svc:web01/nginx", "target:service.backup-age:svc:web01/nginx",
      "target:endpoint.check.latency:Web01/b", "target:endpoint.check.latency:web01/z",
    ])
  }

  @Test("No index → []; alertHistory defaults to 24h")
  func noIndexAndAlerts() {
    #expect(ChartSpecs.forTarget(TargetKey(kind: .host, id: "host:web01"), timeline: nil) == [])
    let alerts = ChartSpecs.alertHistory(timeline: nil)
    #expect(alerts.defaultRange == .h24)
    #expect(alerts.source == .alerts)
    #expect(alerts.id == "alerts")
    #expect(alerts.offeredRanges == [])
    #expect(ChartSpecs.alertHistory(timeline: B.timeline()).offeredRanges == [.h1])
  }

  @Test("Ids and failure keys per source; the failure key never holds a target id")
  func idsAndKeys() {
    let checks = ChartSpec(source: .checks(endpoint: "web/http"), offeredRanges: [], defaultRange: nil)
    #expect(checks.id == "checks:web/http")
    #expect(checks.failureKey == "checks")
    let estate = ChartSpec(source: .estate(query: .engineActiveSeries), offeredRanges: [], defaultRange: nil)
    #expect(estate.id == "estate:engine.active-series")
    #expect(estate.failureKey == "engine.active-series")
  }
}
