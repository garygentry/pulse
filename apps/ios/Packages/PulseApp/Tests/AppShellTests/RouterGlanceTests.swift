import ConnectionStore
import Foundation
import Testing
@testable import AppShell

/// `Router.openSystemURL`: a `via=glance` URL naming a saved server opens as an operator-initiated in-app route
/// (visible switch, no question); everything else behaves exactly like `open(url, origin: .external)`.
@MainActor
@Suite("Router: system URLs from widgets", .timeLimit(.minutes(1)))
struct RouterGlanceTests {
  func openSystem(_ h: RouterHarness, _ link: String) async {
    h.router.openSystemURL(URL(string: link)!)
    await h.router.settle()
  }

  @Test func glanceURLForSavedNonActiveServerSwitchesWithBanner() async throws {
    let h = RouterHarness()
    await openSystem(h, "pulse://open/alert?id=g1&server=\(RouterFixtures.bID)&via=glance")
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls == [RouterFixtures.bID])
    #expect(h.router.banner?.nickname == "Office")
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "g1")])
    #expect(h.router.alert == nil)
  }

  @Test func glanceURLForUnknownServerShowsUnknownServerAlert() async throws {
    let h = RouterHarness()
    await openSystem(h, "pulse://open/alert?id=g1&server=\(RouterFixtures.unsavedID)&via=glance")
    #expect(h.router.alert?.reason == .route(.unknownServer))
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func glanceURLWithoutServerOpensOnActiveServer() async throws {
    let h = RouterHarness()
    await openSystem(h, "pulse://open/alert?id=g2&via=glance")
    #expect(h.directory.switchCalls.isEmpty)
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "g2")])
  }

  @Test func noMarkerAsksLikeExternal() async throws {
    let h = RouterHarness()
    await openSystem(h, "pulse://open/alert?id=e1&server=\(RouterFixtures.bID)")
    let question = try #require(h.router.switchConfirmation)
    #expect(question.server.id == RouterFixtures.bID)
    #expect(question.origin == .external)
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func otherMarkerValueAsksLikeExternal() async throws {
    let h = RouterHarness()
    await openSystem(h, "pulse://open/alert?id=e2&server=\(RouterFixtures.bID)&via=other")
    #expect(h.router.switchConfirmation?.origin == .external)
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func externalOpenForNonActiveServerStillAsks() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=e3&server=\(RouterFixtures.bID)&via=glance", origin: .external)
    #expect(h.router.switchConfirmation?.origin == .external)
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func malformedSystemURLFailsAsBefore() async throws {
    let h = RouterHarness()
    await openSystem(h, "pulse://nowhere/alert?via=glance")
    #expect(h.router.alert?.reason == .route(.malformed))
  }

  @Test func connectLinkGoesToTheConnectHandler() async throws {
    let h = RouterHarness()
    await openSystem(h, "pulse://connect?v=1&url=https%3A%2F%2Fnew.example.com")
    #expect(h.connectLinks.count == 1)
    #expect(h.connectLinks.first?.1 == .external)
    #expect(h.router.alert == nil)
  }

  @Test func glanceURLBeforeTheDirectoryLoadsIsHeldAsExternal() async throws {
    let directory = FakeDirectory(isLoaded: false)
    let h = RouterHarness(directory: directory, readiness: .launching)
    await openSystem(h, "pulse://open/alert?id=g3&server=\(RouterFixtures.bID)&via=glance")
    directory.isLoaded = true
    h.router.setReadiness(.ready)
    await h.router.settle()
    #expect(h.router.switchConfirmation?.origin == .external)
    #expect(h.directory.switchCalls.isEmpty)
  }
}
