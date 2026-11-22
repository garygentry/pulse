import ConnectionStore
import Foundation
import SwiftUI
import Testing
@testable import AppShell

@MainActor
@Suite("Router: active-server changes", .timeLimit(.minutes(1)))
struct ActiveServerChangeTests {
  @Test func switchElsewhereEmptiesMonitoringPathsAndKeepsSettings() {
    let h = RouterHarness()
    for section in AppSection.allCases { h.router.paths[section].append(section.rawValue) }
    h.router.noteActiveServer(RouterFixtures.bID)
    for section in AppSection.allCases where section.isMonitoring { #expect(h.router.paths[section].isEmpty) }
    #expect(h.router.paths[.settings].count == 1)
  }

  @Test func sameServerIsANoOp() {
    let h = RouterHarness()
    h.router.paths[.alerts].append("x")
    h.router.noteActiveServer(RouterFixtures.aID)
    #expect(h.router.paths[.alerts].count == 1)
  }

  @Test func noteAfterRouterDrivenSwitchKeepsTheNewPath() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=b1&server=\(RouterFixtures.bID)", origin: .inApp(operatorInitiated: true))
    #expect(h.alertPath() == [AlertRoute(alertID: "b1")])
    // RootView's onChange for the active id follows the router's switch.
    h.router.noteActiveServer(RouterFixtures.bID)
    #expect(h.alertPath() == [AlertRoute(alertID: "b1")])
  }

  @Test func popToRootEmptiesOneSection() {
    let h = RouterHarness()
    h.router.paths[.estate].append("a")
    h.router.paths[.timeline].append("b")
    h.router.popToRoot(.estate)
    #expect(h.router.paths[.estate].isEmpty)
    #expect(h.router.paths[.timeline].count == 1)
  }
}
