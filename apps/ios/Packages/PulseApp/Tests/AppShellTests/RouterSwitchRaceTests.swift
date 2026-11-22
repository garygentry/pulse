import ConnectionStore
import Foundation
import SwiftUI
import Testing
@testable import AppShell

@MainActor
@Suite("Router: switch races", .timeLimit(.minutes(1)))
struct RouterSwitchRaceTests {
  @Test func laterRouteDuringTheSwitchWins() async throws {
    let directory = FakeDirectory()
    directory.holdSwitches = true
    let h = RouterHarness(directory: directory)
    h.router.open(URL(string: "pulse://open/alert?id=first&server=\(RouterFixtures.bID)")!,
                  origin: .inApp(operatorInitiated: true))
    #expect(await h.until { directory.pendingSwitchCount == 1 })

    // A second route arrives while the switch is still awaiting.
    h.router.open(URL(string: "pulse://open/settings/detail")!, origin: .inApp(operatorInitiated: true))
    #expect(await h.until { h.router.selectedSection == .settings })

    directory.releaseSwitch()
    await h.router.settle()
    #expect(directory.active?.id == RouterFixtures.bID)
    #expect(h.router.banner?.nickname == "Office")  // the switch is still visible
    #expect(h.router.selectedSection == .settings)  // only the later route navigated
    #expect(h.router.paths[.alerts].isEmpty)
    #expect(h.router.paths[.settings].count == 1)
  }

  @Test func laterSwitchRouteWinsOverAnEarlierOne() async throws {
    let directory = FakeDirectory()
    directory.holdSwitches = true
    let h = RouterHarness(directory: directory)
    h.router.open(URL(string: "pulse://open/alert?id=first&server=\(RouterFixtures.bID)")!,
                  origin: .inApp(operatorInitiated: true))
    #expect(await h.until { directory.pendingSwitchCount == 1 })
    h.router.open(URL(string: "pulse://open/alert?id=second&server=\(RouterFixtures.bID)")!,
                  origin: .inApp(operatorInitiated: true))
    #expect(await h.until { directory.pendingSwitchCount == 2 })
    directory.releaseSwitch()
    directory.releaseSwitch()
    await h.router.settle()
    #expect(h.alertPath() == [AlertRoute(alertID: "second")])
  }

  @Test func switchThatDoesNotTakeShowsSwitchFailed() async throws {
    let directory = FakeDirectory()
    directory.switchTakesEffect = false
    let h = RouterHarness(directory: directory)
    h.router.selectedSection = .estate
    await h.open("pulse://open/alert?id=a1&server=\(RouterFixtures.bID)")
    h.router.confirmSwitch()
    await h.router.settle()
    let alert = try #require(h.router.alert)
    #expect(alert.reason == .switchFailed)
    #expect(String(localized: alert.message) == "Pulse couldn't switch to that server. It may have been removed.")
    #expect(h.router.banner == nil)
    #expect(h.router.selectedSection == .overview)
    #expect(h.router.paths[.alerts].isEmpty)
  }

  @Test func serverRemovedDuringTheQuestionShowsSwitchFailed() async throws {
    let directory = FakeDirectory()
    let h = RouterHarness(directory: directory)
    await h.open("pulse://open/alert?id=a1&server=\(RouterFixtures.bID)")
    directory.servers = [RouterFixtures.a]
    h.router.confirmSwitch()
    await h.router.settle()
    #expect(h.router.alert?.reason == .switchFailed)
    #expect(directory.active?.id == RouterFixtures.aID)
  }
}
