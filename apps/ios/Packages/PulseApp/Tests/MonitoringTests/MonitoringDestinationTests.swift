import AppShell
import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

@Suite("MonitoringDestination")
struct MonitoringDestinationTests {
  nonisolated static let destinations: [MonitoringDestination] = [
    .alert(fingerprint: "0123456789abcdef"),
    .target(TargetKey(kind: .host, id: "host:web01")),
    .target(TargetKey(kind: .service, id: "svc:web01/grafana")),
  ]

  @Test("Codable round trip", arguments: destinations)
  func codableRoundTrip(_ destination: MonitoringDestination) throws {
    let data = try JSONEncoder().encode(destination)
    let decoded = try JSONDecoder().decode(MonitoringDestination.self, from: data)
    #expect(decoded == destination)
  }

  @Test("AnyRouteElement equality follows the destination")
  func anyRouteElementEquality() {
    let a = AnyRouteElement(MonitoringDestination.alert(fingerprint: "0123456789abcdef"))
    let same = AnyRouteElement(MonitoringDestination.alert(fingerprint: "0123456789abcdef"))
    let other = AnyRouteElement(MonitoringDestination.alert(fingerprint: "fedcba9876543210"))
    let target = AnyRouteElement(MonitoringDestination.target(TargetKey(kind: .host, id: "host:web01")))
    #expect(a == same)
    #expect(a.hashValue == same.hashValue)
    #expect(a != other)
    #expect(a != target)
    #expect(a.base == AnyHashable(MonitoringDestination.alert(fingerprint: "0123456789abcdef")))
  }

  @Test("RouteIntent.section for every case")
  func routeIntentSection() {
    #expect(RouteIntent.alerts(tab: .firing, filters: .none).section == .alerts)
    #expect(RouteIntent.estate(tab: .inventory).section == .estate)
    #expect(RouteIntent.timeline(range: .h24, selected: nil).section == .timeline)
  }
}
