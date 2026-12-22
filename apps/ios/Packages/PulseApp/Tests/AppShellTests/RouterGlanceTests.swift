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

  /// A widget tap usually cold-launches the app, so the URL arrives before the saved list loads. It is held
  /// unclassified and classified once the list has loaded: a saved server still switches without a question.
  @Test func glanceURLBeforeTheDirectoryLoadsIsClassifiedOnceLoaded() async throws {
    let directory = FakeDirectory(isLoaded: false)
    let h = RouterHarness(directory: directory, readiness: .launching)
    await openSystem(h, "pulse://open/alert?id=g3&server=\(RouterFixtures.bID)&via=glance")
    #expect(h.router.pending != nil)
    #expect(h.directory.switchCalls.isEmpty)
    directory.isLoaded = true
    h.router.setReadiness(.ready)
    await h.router.settle()
    #expect(h.router.pending == nil)
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls == [RouterFixtures.bID])
    #expect(h.router.banner?.nickname == "Office")
    #expect(h.alertPath() == [AlertRoute(alertID: "g3")])
  }

  @Test func glanceURLBeforeTheDirectoryLoadsForUnsavedServerShowsUnknownServer() async throws {
    let directory = FakeDirectory(isLoaded: false)
    let h = RouterHarness(directory: directory, readiness: .launching)
    await openSystem(h, "pulse://open/alert?id=g4&server=\(RouterFixtures.unsavedID)&via=glance")
    directory.isLoaded = true
    h.router.setReadiness(.ready)
    await h.router.settle()
    #expect(h.router.alert?.reason == .route(.unknownServer))
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls.isEmpty)
  }

  /// While the composition root's launch set-up runs (it may still switch servers), routes are held, and a glance
  /// route is classified and delivered once it ends.
  @Test func launchSetupHoldsRoutesUntilItEnds() async throws {
    let h = RouterHarness()
    h.router.isLaunchSetupRunning = true
    await openSystem(h, "pulse://open/alert?id=g5&server=\(RouterFixtures.bID)&via=glance")
    #expect(h.router.pending != nil)
    #expect(h.directory.switchCalls.isEmpty)
    h.router.isLaunchSetupRunning = false
    await h.router.settle()
    #expect(h.router.pending == nil)
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls == [RouterFixtures.bID])
    #expect(h.alertPath() == [AlertRoute(alertID: "g5")])
  }
}
