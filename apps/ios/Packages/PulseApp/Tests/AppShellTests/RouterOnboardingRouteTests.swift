import ConnectionStore
import Foundation
import Testing
@testable import AppShell

/// The built-in `onboarding` route: with servers it lands on Settings and presents the add-server flow once; while
/// onboarding is showing it is dropped and never opens Add later.
@MainActor
@Suite("Router: onboarding route", .timeLimit(.minutes(1)))
struct RouterOnboardingRouteTests {
  static let link = "pulse://open/onboarding?via=glance"

  final class Counter {
    var calls = 0
  }

  func harness(directory: FakeDirectory = FakeDirectory(), readiness: ShellReadiness? = .ready)
    -> (RouterHarness, Counter) {
    let h = RouterHarness(directory: directory, readiness: readiness)
    let counter = Counter()
    h.router.addServerPresenter = { counter.calls += 1 }
    return (h, counter)
  }

  @Test func withServersSelectsSettingsAndPresentsOnce() async throws {
    let (h, counter) = harness()
    h.router.selectedSection = .estate
    h.router.openSystemURL(URL(string: Self.link)!)
    await h.router.settle()
    #expect(h.router.selectedSection == .settings)
    #expect(counter.calls == 1)
    #expect(h.router.alert == nil)
  }

  @Test func presenterRunsAfterTheTabSwitch() async throws {
    let (h, _) = harness()
    var sectionAtPresent: AppSection?
    h.router.addServerPresenter = { [router = h.router] in sectionAtPresent = router.selectedSection }
    await h.open(Self.link)
    #expect(sectionAtPresent == .settings)
  }

  @Test func settingsRouteDoesNotPresent() async throws {
    let (h, counter) = harness()
    await h.open("pulse://open/settings")
    #expect(h.router.selectedSection == .settings)
    #expect(counter.calls == 0)
  }

  @Test func nilPresenterLandsOnSettingsOnly() async throws {
    let h = RouterHarness()
    await h.open(Self.link)
    #expect(h.router.selectedSection == .settings)
    #expect(h.router.alert == nil)
  }

  @Test func routeDuringOnboardingIsDroppedAndNeverPresentsLater() async throws {
    let directory = FakeDirectory(servers: [], active: nil)
    let (h, counter) = harness(directory: directory, readiness: .onboarding)
    h.router.openSystemURL(URL(string: Self.link)!)
    await h.router.settle()
    #expect(h.router.pending == nil)
    // The first server is saved; the shell mounts.
    directory.servers = [RouterFixtures.a]
    directory.active = RouterFixtures.a
    h.router.noteActiveServer(RouterFixtures.aID)
    h.router.setReadiness(.ready)
    await h.router.settle()
    #expect(counter.calls == 0)
    #expect(h.router.selectedSection == .overview)
  }

  @Test func routeHeldAtLaunchIsClearedWhenOnboardingShows() async throws {
    let directory = FakeDirectory(isLoaded: false, servers: [], active: nil)
    let (h, counter) = harness(directory: directory, readiness: .launching)
    h.router.openSystemURL(URL(string: Self.link)!)
    await h.router.settle()
    #expect(h.router.pending != nil)
    directory.isLoaded = true
    h.router.setReadiness(.onboarding)
    await h.router.settle()
    #expect(h.router.pending == nil)
    directory.servers = [RouterFixtures.a]
    directory.active = RouterFixtures.a
    h.router.noteActiveServer(RouterFixtures.aID)
    h.router.setReadiness(.ready)
    await h.router.settle()
    #expect(counter.calls == 0)
  }

  @Test func onboardingRouteToOtherServerPresentsAfterTheSwitch() async throws {
    let (h, counter) = harness()
    await h.open("pulse://open/onboarding?server=\(RouterFixtures.bID)", origin: .inApp(operatorInitiated: true))
    #expect(h.directory.switchCalls == [RouterFixtures.bID])
    #expect(h.router.selectedSection == .settings)
    #expect(counter.calls == 1)
  }
}
