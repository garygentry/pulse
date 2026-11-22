import ConnectionStore
import Foundation
import PulseKit
import SwiftUI
import Testing
@testable import AppShell

@MainActor
@Suite("Router: incompatible server", .timeLimit(.minutes(1)))
struct RouterIncompatibleTests {
  @Test(arguments: [IncompatibleSide.updateApp, .updateServer])
  func monitoringRouteSelectsTabButPushesNothing(_ side: IncompatibleSide) async throws {
    let h = RouterHarness(directory: FakeDirectory(state: .incompatible(side)))
    h.router.paths[.alerts] = Router.makePath([AnyRouteElement(AlertRoute(alertID: "old"))])
    await h.open("pulse://open/alert?id=a1")
    #expect(h.router.alert == nil)
    #expect(h.router.selectedSection == .alerts)
    #expect(h.router.paths[.alerts].isEmpty)
  }

  @Test func settingsRouteStillAppliesItsPath() async throws {
    let h = RouterHarness(directory: FakeDirectory(state: .incompatible(.updateServer)))
    await h.open("pulse://open/settings/detail")
    #expect(h.router.selectedSection == .settings)
    #expect(h.router.paths[.settings].count == 1)
  }

  @Test func compatibleServerAppliesTheMonitoringPath() async throws {
    let h = RouterHarness(directory: FakeDirectory(state: .unreachable))
    await h.open("pulse://open/alert?id=a1")
    #expect(h.alertPath() == [AlertRoute(alertID: "a1")])
  }
}
