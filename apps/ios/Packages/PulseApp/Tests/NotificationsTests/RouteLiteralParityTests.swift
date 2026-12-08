import AppShell
import MonitoringCore
import Testing
@testable import Notifications

/// Pins the route literals the tap planner passes to the monitoring grammar and the foundation's built-in paths.
@MainActor
@Suite("Route literal parity")
struct RouteLiteralParityTests {
  @Test func literalsMatchTheGrammar() {
    #expect(TapPlanner.alertPath == MonitoringRouteGrammar.Path.alert)
    #expect(TapPlanner.alertsPath == MonitoringRouteGrammar.Path.alerts)
    #expect(TapPlanner.fingerprintKey == MonitoringRouteGrammar.Key.fp)
  }

  @Test func alertParses() throws {
    let result = MonitoringRouteGrammar.parse(path: TapPlanner.alertPath,
                                              params: [TapPlanner.fingerprintKey: "0000000000000001"])
    _ = try result.get()
  }

  @Test func alertsParsesToFiringWithoutFilters() {
    #expect(MonitoringRouteGrammar.parse(path: TapPlanner.alertsPath, params: [:])
      == .success(.alerts(tab: .firing, filters: .none)))
  }

  @Test func homeIsBuiltIn() {
    #expect(RouteRegistry.builtInPaths.contains(TapPlanner.homePath))
  }
}
