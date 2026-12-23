import ConnectionStore
import Foundation
import SwiftUI
import Testing
@testable import AppShell

/// Routes during cold launch, onboarding or an app-target sheet are held (latest wins), then delivered.
@MainActor
@Suite("Router: pending routes", .timeLimit(.minutes(1)))
struct RouterPendingTests {
  static let alertLink = "pulse://open/alert?id=held"

  func isHeldApp(_ router: Router) -> Bool {
    if case .app = router.pending { return true }
    return false
  }

  func isHeldConnect(_ router: Router) -> Bool {
    if case .connect = router.pending { return true }
    return false
  }

  @Test func appRouteBeforeLoadIsHeldThenDelivered() async throws {
    let directory = FakeDirectory(isLoaded: false)
    let h = RouterHarness(directory: directory, readiness: .launching)
    await h.open(Self.alertLink)
    #expect(isHeldApp(h.router))
    #expect(h.router.selectedSection == .overview)
    #expect(h.router.alert == nil)

    directory.isLoaded = true
    h.router.setReadiness(.ready)
    h.router.noteActiveServer(directory.active?.id)
    await h.router.settle()
    #expect(h.router.pending == nil)
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "held")])
  }

  @Test func connectLinkBeforeLoadIsHeld() async throws {
    let directory = FakeDirectory(isLoaded: false, servers: [], active: nil, state: nil)
    let h = RouterHarness(directory: directory, readiness: .launching)
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Fnew.example.com")
    #expect(isHeldConnect(h.router))
    #expect(h.connectLinks.isEmpty)

    directory.isLoaded = true
    h.router.setReadiness(.onboarding)
    await h.router.settle()
    #expect(h.router.pending == nil)
    #expect(h.connectLinks.count == 1)
  }

  @Test func onlyTheLatestHeldRouteIsDelivered() async throws {
    let directory = FakeDirectory(isLoaded: false)
    let h = RouterHarness(directory: directory, readiness: .launching)
    await h.open("pulse://open/alert?id=first")
    await h.open("pulse://open/alert?id=second")
    directory.isLoaded = true
    h.router.setReadiness(.ready)
    await h.router.settle()
    #expect(h.alertPath() == [AlertRoute(alertID: "second")])
    #expect(h.router.alert == nil)
  }

  @Test func appRouteDuringOnboardingStaysHeldUntilReady() async throws {
    let directory = FakeDirectory(servers: [], active: nil, state: nil)
    let h = RouterHarness(directory: directory, readiness: .onboarding)
    // `url=` names the server the operator is about to add.
    await h.open("pulse://open/alert?id=new&url=https%3A%2F%2Fpulse.example.com")
    #expect(isHeldApp(h.router))
    #expect(h.router.alert == nil)

    directory.servers = [RouterFixtures.a]
    directory.active = RouterFixtures.a
    directory.state = .loading(serverStarting: false)
    h.router.setReadiness(.ready)
    h.router.noteActiveServer(RouterFixtures.aID)
    await h.router.settle()
    #expect(h.router.pending == nil)
    #expect(h.router.alert == nil)
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "new")])
  }

  @Test func connectLinkDuringOnboardingIsDeliveredAtOnce() async throws {
    let directory = FakeDirectory(servers: [], active: nil, state: nil)
    let h = RouterHarness(directory: directory, readiness: .onboarding)
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Fnew.example.com")
    #expect(h.router.pending == nil)
    #expect(h.connectLinks.count == 1)
  }

  @Test func appModalHoldsAppRoutesUntilItCloses() async throws {
    let h = RouterHarness()
    h.router.isAppModalPresented = true
    await h.open(Self.alertLink)
    #expect(isHeldApp(h.router))
    #expect(h.router.selectedSection == .overview)

    h.router.isAppModalPresented = false
    await h.router.settle()
    #expect(h.router.pending == nil)
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "held")])
  }

  @Test func appRouteWaitsUntilTheClosingSheetHasLeftTheScreen() async throws {
    let h = RouterHarness()
    h.router.isAppModalPresented = true
    h.router.sheetAppeared()
    await h.open(Self.alertLink)

    h.router.isAppModalPresented = false  // the sheet starts to close
    await h.router.settle()
    #expect(isHeldApp(h.router))
    #expect(h.alertPath().isEmpty)

    h.router.sheetDisappeared()
    await h.router.settle()
    #expect(h.router.pending == nil)
    #expect(h.router.selectedSection == .alerts)
    #expect(h.alertPath() == [AlertRoute(alertID: "held")])
  }

  @Test func appRouteClosesTheSwitcherAndWaitsUntilItHasLeftTheScreen() async throws {
    let h = RouterHarness()
    h.router.isSwitcherPresented = true
    h.router.sheetAppeared()
    await h.open(Self.alertLink)
    #expect(h.router.isSwitcherPresented == false)
    #expect(isHeldApp(h.router))
    #expect(h.alertPath().isEmpty)

    h.router.sheetDisappeared()
    await h.router.settle()
    #expect(h.alertPath() == [AlertRoute(alertID: "held")])
  }

  @Test func appRouteWaitsForTheLastOfTwoSheets() async throws {
    let h = RouterHarness()
    h.router.sheetAppeared()
    h.router.sheetAppeared()
    await h.open(Self.alertLink)
    h.router.sheetDisappeared()
    await h.router.settle()
    #expect(isHeldApp(h.router))
    h.router.sheetDisappeared()
    await h.router.settle()
    #expect(h.alertPath() == [AlertRoute(alertID: "held")])
  }

  @Test func appModalDoesNotHoldConnectLinks() async throws {
    let h = RouterHarness()
    h.router.isAppModalPresented = true
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Fnew.example.com")
    #expect(h.connectLinks.count == 1)
  }

  @Test func leavingReadyResetsNavigation() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=a1")
    h.router.paths[.settings].append("about")
    h.router.isSwitcherPresented = true
    await h.open("pulse://open/alert?id=b1&server=\(RouterFixtures.bID)")
    #expect(h.router.switchConfirmation != nil)
    await h.open("pulse://open/nowhere")
    let alert = h.router.alert
    h.router.selectedSection = .alerts

    h.router.setReadiness(.onboarding)
    for section in AppSection.allCases { #expect(h.router.paths[section].isEmpty) }
    #expect(h.router.selectedSection == .overview)
    #expect(h.router.switchConfirmation == nil)
    #expect(h.router.isSwitcherPresented == false)
    #expect(h.router.alert == alert)  // a failure already showing stays visible
  }
}
