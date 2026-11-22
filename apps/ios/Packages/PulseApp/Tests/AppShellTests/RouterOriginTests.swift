import ConnectionStore
import Foundation
import SwiftUI
import Testing
@testable import AppShell

/// With active A and saved B, the route's origin decides between asking and a visible switch.
@MainActor
@Suite("Router: origin decides ask or switch", .timeLimit(.minutes(1)))
struct RouterOriginTests {
  static let toB = "pulse://open/alert?id=a1&server=\(RouterFixtures.bID)"

  @Test func externalToOtherServerAsks() async throws {
    let h = RouterHarness()
    await h.open(Self.toB, origin: .external)
    let question = try #require(h.router.switchConfirmation)
    #expect(question.server.id == RouterFixtures.bID)
    #expect(question.server.nickname == "Office")
    #expect(question.server.baseURL == RouterFixtures.b.baseURL)
    #expect(question.origin == .external)
    #expect(h.directory.switchCalls.isEmpty)
    #expect(h.router.selectedSection == .overview)
    #expect(h.router.paths[.alerts].isEmpty)
  }

  @Test func confirmSwitchesShowsBannerAndNavigates() async throws {
    let h = RouterHarness()
    await h.open(Self.toB)
    h.router.confirmSwitch()
    await h.router.settle()
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls == [RouterFixtures.bID])
    #expect(h.router.banner?.nickname == "Office")
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "a1")])
  }

  @Test func declineChangesNothing() async throws {
    let h = RouterHarness()
    h.router.paths[.alerts] = Router.makePath([AnyRouteElement(AlertRoute(alertID: "kept"))])
    h.router.selectedSection = .estate
    await h.open(Self.toB)
    h.router.declineSwitch()
    await h.router.settle()
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls.isEmpty)
    #expect(h.router.banner == nil)
    #expect(h.router.selectedSection == .estate)
    #expect(h.alertPath() == [AlertRoute(alertID: "kept")])
  }

  @Test func inAppNotOperatorInitiatedAsksLikeExternal() async throws {
    let h = RouterHarness()
    await h.open(Self.toB, origin: .inApp(operatorInitiated: false))
    let question = try #require(h.router.switchConfirmation)
    #expect(question.server.id == RouterFixtures.bID)
    #expect(question.origin == .inApp(operatorInitiated: false))
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func operatorInitiatedSwitchesVisiblyWithoutAsking() async throws {
    let h = RouterHarness()
    await h.open(Self.toB, origin: .inApp(operatorInitiated: true))
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls == [RouterFixtures.bID])
    #expect(h.router.banner?.nickname == "Office")
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "a1")])
  }

  @Test func openPathFromANotificationSwitches() async throws {
    let h = RouterHarness()
    h.router.open(path: "/Alert", server: RouterFixtures.bID, params: ["id": "n1", "server": "x", "url": "y"],
                  origin: .inApp(operatorInitiated: true))
    await h.router.settle()
    #expect(h.directory.switchCalls == [RouterFixtures.bID])
    #expect(h.alertPath() == [AlertRoute(alertID: "n1")])
  }

  @Test func routeToActiveServerNavigatesDirectly() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=a2&server=\(RouterFixtures.aID)")
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls.isEmpty)
    #expect(h.router.banner == nil)
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "a2")])
  }

  @Test func addressSelectorResolvesTheSavedServer() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=a3&url=HTTPS%3A%2F%2FPULSE-B.example.com%2F")
    let question = try #require(h.router.switchConfirmation)
    #expect(question.server.id == RouterFixtures.bID)
  }

  @Test func builtInRoutesNavigate() async throws {
    let h = RouterHarness()
    h.router.selectedSection = .estate
    await h.open("pulse://open/settings")
    #expect(h.router.selectedSection == .settings)
    await h.open("pulse://open/home")
    #expect(h.router.selectedSection == .overview)
    #expect(h.router.alert == nil)
  }

  @Test func navigationReplacesOnlyTheTargetTab() async throws {
    let h = RouterHarness()
    h.router.paths[.alerts] = Router.makePath([AnyRouteElement(AlertRoute(alertID: "old")),
                                               AnyRouteElement(AlertRoute(alertID: "older"))])
    h.router.paths[.estate].append("host")
    await h.open("pulse://open/alert?id=new")
    #expect(h.alertPath() == [AlertRoute(alertID: "new")])
    #expect(h.router.paths[.estate].count == 1)
  }

  @Test func bannerClearsAfterItsDuration() async throws {
    let h = RouterHarness()
    h.router.showSwitchBanner(nickname: "Office")
    #expect(h.router.banner?.nickname == "Office")
    #expect(await h.clock.waitForSleepers(1))
    await h.clock.advance(by: ShellTiming.switchBanner - .milliseconds(1))
    #expect(h.router.banner != nil)
    await h.clock.advance(by: .milliseconds(1))
    #expect(await h.until { h.router.banner == nil })
  }

  @Test func newerBannerIsNotClearedByTheOlderTimer() async throws {
    let h = RouterHarness()
    h.router.showSwitchBanner(nickname: "Home lab")
    #expect(await h.clock.waitForSleepers(1))
    await h.clock.advance(by: .seconds(2))
    h.router.showSwitchBanner(nickname: "Office")
    #expect(await h.clock.waitForSleepers(1))
    await h.clock.advance(by: .seconds(2))
    #expect(h.router.banner?.nickname == "Office")
    await h.clock.advance(by: .seconds(2))
    #expect(await h.until { h.router.banner == nil })
  }
}
