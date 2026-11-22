import ConnectionStore
import Foundation
import PulseKit
import SwiftUI
import Testing
@testable import AppShell

/// Every failure is shown, lands on a safe screen and never switches.
@MainActor
@Suite("Router: failures are visible", .timeLimit(.minutes(1)))
struct RouterFailureTests {
  struct Row: Sendable, CustomTestStringConvertible {
    let link: String
    let reason: RouteError
    let english: String
    var testDescription: String { link }
  }

  nonisolated static let unknownServer = "This link names a server that isn't saved in Pulse. Add that server, then open the link again."
  nonisolated static let malformed = "This isn't a Pulse link the app understands."

  nonisolated static let rows: [Row] = [
    Row(link: "pulse://open/alert?id=a1&server=\(RouterFixtures.unsavedID)", reason: .unknownServer,
        english: unknownServer),
    Row(link: "pulse://open/alert?id=a1&server=not-a-uuid", reason: .unknownServer, english: unknownServer),
    Row(link: "pulse://open/alert?id=a1&url=https%3A%2F%2Fother.example.com", reason: .unknownServer,
        english: unknownServer),
    Row(link: "pulse://open/alert?id=a1&url=http%3A%2F%2Fpulse.example.com", reason: .unknownServer,
        english: unknownServer),
    Row(link: "pulse://open/alert?id=a1&url=%20", reason: .unknownServer, english: unknownServer),
    Row(link: "pulse://open/nowhere", reason: .unknownPath("nowhere"),
        english: "This link points to a screen this version of Pulse doesn't have. Updating the app may help."),
    Row(link: "pulse://open/alert", reason: .invalidParameters("id"),
        english: "This link is missing information, or has a value Pulse can't use."),
    Row(link: "pulse://open/alert?id=missing", reason: .destinationNotFound,
        english: "What this link points to doesn't exist on this server any more."),
    Row(link: "pulse://open/throws-not-ready", reason: .notReady, english: malformed),
    Row(link: "pulse://open/throws-unknown-path", reason: .unknownPath("x"),
        english: "This link points to a screen this version of Pulse doesn't have. Updating the app may help."),
    Row(link: "pulse://open/throws-unknown-server", reason: .unknownServer, english: unknownServer),
    Row(link: "pulse://open/throws-malformed", reason: .malformed, english: malformed),
    Row(link: "pulse://open/a..b", reason: .malformed, english: malformed),
    Row(link: "pulse://nowhere/home", reason: .malformed, english: malformed),
    Row(link: "https://pulse.example.com/open/home", reason: .malformed, english: malformed),
    Row(link: "pulse://open:1/home", reason: .malformed, english: malformed),
  ]

  @Test(arguments: rows)
  func failureIsShownAndLandsOnOverview(_ row: Row) async throws {
    let h = RouterHarness()
    h.router.selectedSection = .estate
    h.router.paths[.overview].append("detail")
    await h.open(row.link)
    let alert = try #require(h.router.alert)
    #expect(alert.reason == .route(row.reason))
    #expect(alert.accessibilityIdentifier == "route.alert")
    #expect(String(localized: alert.title) == "Couldn't open link")
    #expect(String(localized: alert.message) == row.english)
    #expect(h.router.selectedSection == .overview)
    #expect(h.router.paths[.overview].isEmpty)
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func handlerErrorForNonActiveServerNeverAsks() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?server=\(RouterFixtures.bID)")
    #expect(h.router.alert?.reason == .route(.invalidParameters("id")))
    #expect(h.router.switchConfirmation == nil)
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func invalidOpenPathFailsAsMalformed() async throws {
    let h = RouterHarness()
    h.router.open(path: "Not Valid", server: nil, params: [:], origin: .inApp(operatorInitiated: true))
    await h.router.settle()
    #expect(h.router.alert?.reason == .route(.malformed))
  }

  @Test func rejectedConnectLinkWithoutMessageUsesGenericText() async throws {
    let h = RouterHarness()
    h.router.selectedSection = .estate
    h.router.paths[.estate].append("host")
    await h.open("pulse://connect?v=1&url=http%3A%2F%2Fpulse.example.com")
    let alert = try #require(h.router.alert)
    #expect(alert.reason == .linkRejected(.notHTTPS))
    #expect(alert.accessibilityIdentifier == "route.alert")
    #expect(String(localized: alert.title) == "Couldn't open link")
    #expect(String(localized: alert.message) == "This connect link isn't valid.")
    #expect(h.router.selectedSection == .estate)
    #expect(h.router.paths[.estate].count == 1)
    #expect(h.connectLinks.isEmpty)
  }

  @Test func rejectedConnectLinkUsesSuppliedCauseAndFix() async throws {
    let h = RouterHarness()
    let cause = LocalizedStringResource("test.cause", defaultValue: "Not secure")
    let fix = LocalizedStringResource("test.fix", defaultValue: "Use an https address")
    var asked: [LinkRejection] = []
    h.router.linkRejectionMessage = { rejection in
      asked.append(rejection)
      return LinkRejectionText(id: "link.notHTTPS", cause: cause, fix: fix)
    }
    await h.open("pulse://connect?v=1&url=http%3A%2F%2Fpulse.example.com")
    let alert = try #require(h.router.alert)
    #expect(asked == [.notHTTPS])
    #expect(alert.title == cause)
    #expect(alert.message == fix)
    #expect(alert.accessibilityIdentifier == "rejection.link.notHTTPS")
    #expect(h.connectLinks.isEmpty)
  }

  @Test func validConnectLinkGoesToTheHandler() async throws {
    let h = RouterHarness()
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Fnew.example.com")
    #expect(h.connectLinks.count == 1)
    #expect(h.connectLinks.first?.0.baseURL == RouterFixtures.normalised("https://new.example.com"))
    #expect(h.connectLinks.first?.1 == .external)
    #expect(h.router.alert == nil)
    #expect(h.directory.switchCalls.isEmpty)
  }

  @Test func connectLinkWaitsForTheSwitcherToClose() async throws {
    let h = RouterHarness()
    h.router.isSwitcherPresented = true
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Ffirst.example.com")
    #expect(h.router.isSwitcherPresented == false)
    #expect(h.connectLinks.isEmpty)
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Fsecond.example.com")
    #expect(h.connectLinks.isEmpty)
    h.router.switcherDidDismiss()
    #expect(h.connectLinks.count == 1)
    #expect(h.connectLinks.first?.0.baseURL == RouterFixtures.normalised("https://second.example.com"))
    h.router.switcherDidDismiss()
    #expect(h.connectLinks.count == 1)
  }

  @Test func connectLinkSupersedesAPendingSwitchQuestion() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=a1&server=\(RouterFixtures.bID)")
    #expect(h.router.switchConfirmation != nil)
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Fnew.example.com")
    #expect(h.router.switchConfirmation == nil)
    #expect(h.connectLinks.count == 1)
  }

  @Test func missingConnectHandlerIsAProgrammerErrorAndShowsMalformed() async throws {
    let h = RouterHarness(connectHandler: false)
    await h.open("pulse://connect?v=1&url=https%3A%2F%2Fnew.example.com")
    #expect(h.programmerErrors.messages.count == 1)
    #expect(h.router.alert?.reason == .route(.malformed))
  }

  @Test func malformedLinkWhileLaunchingDoesNotNavigate() async throws {
    let h = RouterHarness(readiness: .launching)
    h.router.selectedSection = .estate
    await h.open("pulse://open/")
    #expect(h.router.alert?.reason == .route(.malformed))
    #expect(h.router.selectedSection == .estate)
  }
}
