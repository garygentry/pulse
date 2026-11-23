import AppShell
import ConnectionStore
import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

/// The Monitoring route handlers: registration, per-path destinations and inbox effects, rejections.
@MainActor
@Suite("MonitoringRoutes", .serialized)
struct MonitoringRoutesTests {
  static let x = Fixtures.a.id
  static let y = Fixtures.b.id
  static let fp = "0000000000000001"

  static func request(_ path: String, _ params: [String: String] = [:], server: ServerID = x) -> RouteRequest {
    RouteRequest(path: path, server: server, params: params, origin: .external)
  }

  @Test("register adds the five Monitoring paths")
  func registersFivePaths() {
    let registry = RouteRegistry()
    MonitoringRoutes.register(in: registry)
    for path in ["alert", "target", "alerts", "estate", "timeline"] {
      #expect(registry.isRegistered(path), "\(path) is not registered")
    }
    #expect(MonitoringRouteGrammar.Path.all.count == 5)
  }

  @Test("detail routes push one destination and supersede")
  func detailRoutes() throws {
    let alert = try MonitoringRoutes.resolve(Self.request("alert", ["fp": Self.fp]))
    #expect(alert.destination == RouteDestination(
      section: .alerts, path: [AnyRouteElement(MonitoringDestination.alert(fingerprint: Self.fp))]))
    #expect(alert.effect == .supersede)

    let target = try MonitoringRoutes.resolve(Self.request("target", ["kind": "host", "id": "host:web01"]))
    let key = TargetKey(kind: .host, id: "host:web01")
    #expect(target.destination == RouteDestination(
      section: .estate, path: [AnyRouteElement(MonitoringDestination.target(key))]))
    #expect(target.effect == .supersede)
  }

  @Test("list routes land on the root and post for the request's server")
  func listRoutes() throws {
    let alerts = try MonitoringRoutes.resolve(
      Self.request("alerts", ["tab": "catalog", "sev": "critical", "kiosk": "1"], server: Self.y))
    #expect(alerts.destination == RouteDestination(section: .alerts))
    #expect(alerts.effect == .post(
      .alerts(tab: .catalog, filters: FacetSelection(values: [.severity: ["critical"]])), server: Self.y))

    let estate = try MonitoringRoutes.resolve(Self.request("estate", ["tab": "findings"]))
    #expect(estate.destination == RouteDestination(section: .estate))
    #expect(estate.effect == .post(.estate(tab: .findings), server: Self.x))

    let timeline = try MonitoringRoutes.resolve(Self.request("timeline", ["range": "6h", "sel": "host:web01"]))
    #expect(timeline.destination == RouteDestination(section: .timeline))
    #expect(timeline.effect == .post(.timeline(range: .h6, selected: "host:web01"), server: Self.x))

    let defaults = try MonitoringRoutes.resolve(Self.request("alerts"))
    #expect(defaults.effect == .post(.alerts(tab: .firing, filters: .none), server: Self.x))
  }

  struct Rejection: Sendable, CustomTestStringConvertible {
    let path: String
    let params: [String: String]
    let name: String
    var testDescription: String { "\(path) → \(name)" }
  }

  nonisolated static let rejections: [Rejection] = [
    .init(path: "alert", params: [:], name: "fp"),
    .init(path: "alert", params: ["fp": "xyz"], name: "fp"),
    .init(path: "target", params: ["kind": "endpoint", "id": "x"], name: "kind"),
    .init(path: "target", params: ["kind": "host"], name: "id"),
    .init(path: "alerts", params: ["tab": "bogus"], name: "tab"),
    .init(path: "alerts", params: ["ack": "maybe"], name: "ack"),
    .init(path: "estate", params: ["tab": "bogus"], name: "tab"),
    .init(path: "timeline", params: ["range": "2d"], name: "range"),
    .init(path: "timeline", params: ["sel": "web01"], name: "sel"),
    .init(path: "nowhere", params: [:], name: "path"),
  ]

  @Test("a rejection throws invalidParameters(name) and leaves the inbox unchanged", arguments: rejections)
  func rejectionHasNoEffect(_ rejection: Rejection) {
    let clock = TestClock()
    let inbox = MonitoringRouteInbox(clock: clock)
    inbox.post(.estate(tab: .coverage), server: Self.x)
    let before = inbox.pending
    #expect(throws: RouteError.invalidParameters(rejection.name)) {
      try MonitoringRoutes.handle(Self.request(rejection.path, rejection.params), inbox: inbox)
    }
    #expect(inbox.pending == before)
  }

  @Test("routeHandler effects apply on the shared inbox in handler order")
  func handlersApplyInOrder() async throws {
    let inbox = MonitoringRouteInbox.shared
    inbox.supersede()
    defer { inbox.supersede() }

    _ = try MonitoringRoutes.routeHandler(Self.request("estate", ["tab": "findings"]))
    _ = try MonitoringRoutes.routeHandler(Self.request("timeline", ["range": "7d"], server: Self.y))
    let applied = await settle { inbox.pending[.timeline] != nil }
    #expect(applied)
    for _ in 0..<10 { await Task.yield() }

    #expect(inbox.pending.count == 1)
    #expect(inbox.pending[.estate] == nil)
    #expect(inbox.pending[.timeline]?.intent == .timeline(range: .d7, selected: nil))
    #expect(inbox.pending[.timeline]?.server == Self.y)
  }
}
