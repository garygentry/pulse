import Foundation
import PulseTestSupport
import Testing
@testable import AppShell

/// A route that arrives while a section or detail has its own sheet or dialog open: it closes them and is delivered once
/// they have left the screen, and is never lost.
@MainActor
@Suite("Router: a screen's own sheets", .timeLimit(.minutes(1)))
struct RouterScreenPresentationTests {
  static let alertLink = "pulse://open/alert?id=held"
  static let delivered = [AlertRoute(alertID: "held")]

  /// Counts the router's close calls.
  final class Sheet {
    let id = UUID()
    var closes = 0
  }

  func show(_ router: Router) -> Sheet {
    let sheet = Sheet()
    router.screenPresentationAppeared(sheet.id) { sheet.closes += 1 }
    return sheet
  }

  @Test func routeClosesTheSheetAndWaitsUntilItHasLeft() async throws {
    let h = RouterHarness()
    let sheet = show(h.router)
    await h.open(Self.alertLink)
    #expect(sheet.closes == 1)
    #expect(h.router.isClosingScreenPresentations)
    #expect(h.alertPath().isEmpty)

    h.router.screenPresentationDisappeared(sheet.id)
    await h.router.settle()
    #expect(h.alertPath() == Self.delivered)
    #expect(h.router.selectedSection == .alerts)
    #expect(!h.router.isClosingScreenPresentations)
  }

  @Test func routeWaitsForEverySheetIncludingOneOpenedMeanwhile() async throws {
    let h = RouterHarness()
    let first = show(h.router)
    await h.open(Self.alertLink)
    let second = show(h.router)
    #expect(second.closes == 1)
    h.router.screenPresentationDisappeared(first.id)
    await h.router.settle()
    #expect(h.alertPath().isEmpty)
    h.router.screenPresentationDisappeared(second.id)
    await h.router.settle()
    #expect(h.alertPath() == Self.delivered)
  }

  @Test func latestRouteWinsWhileTheSheetCloses() async throws {
    let h = RouterHarness()
    let sheet = show(h.router)
    await h.open("pulse://open/alert?id=first")
    await h.open(Self.alertLink)
    #expect(sheet.closes == 1)
    h.router.screenPresentationDisappeared(sheet.id)
    await h.router.settle()
    #expect(h.alertPath() == Self.delivered)
  }

  @Test func dialogCountsAsOnScreenUntilNothingIsPresented() async throws {
    let h = RouterHarness()
    let dialog = show(h.router)
    h.screen.isPresenting = true
    await h.open(Self.alertLink)
    #expect(await h.clock.waitForSleepers(1))  // the close limit
    h.router.screenDialogClosing(dialog.id)
    for _ in 0..<3 {
      #expect(await h.clock.waitForSleepers(2))
      await h.clock.advance(by: ShellTiming.dialogPoll)
    }
    #expect(await h.clock.waitForSleepers(2))
    #expect(h.alertPath().isEmpty)
    h.screen.isPresenting = false
    await h.clock.advance(by: ShellTiming.dialogPoll)
    #expect(await h.until { h.alertPath() == Self.delivered })
  }

  /// A dialog the operator closed, followed by something else that stays presented (an alert about its failure, an app
  /// sheet): it stops counting once its own controller is gone, so a later route does not wait out the close limit.
  @Test func dialogClosedByHandStopsCountingOnceItsOwnControllerIsGone() async throws {
    let h = RouterHarness()
    let dialog = show(h.router)
    let own = RouterHarness.Screen.Presented()
    h.screen.top = own
    h.router.screenDialogClosing(dialog.id)
    h.screen.top = RouterHarness.Screen.Presented()  // what follows it, and stays
    h.screen.isPresenting = true
    #expect(await h.clock.waitForSleepers(1))
    own.isPresented = false
    await h.clock.advance(by: ShellTiming.dialogPoll)

    #expect(await h.until { h.clock.sleeperCount == 0 })
    await h.open(Self.alertLink)
    #expect(h.alertPath() == Self.delivered)
    #expect(!h.router.isClosingScreenPresentations)
    #expect(h.clock.sleeperCount == 0)  // no close limit was started: nothing is stuck
  }

  /// "Switch" answers the router's own question, which then takes about half a second to leave the screen. The switch
  /// is made at once and its screen is pushed only when the question has left.
  @Test func confirmedSwitchPushesOnlyAfterTheQuestionHasLeft() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=held&server=\(RouterFixtures.bID)")
    #expect(h.router.switchConfirmation != nil)
    let question = show(h.router)

    h.router.confirmSwitch()
    #expect(await h.until { h.router.banner != nil })
    #expect(h.directory.active?.id == RouterFixtures.bID)
    #expect(await h.clock.waitForSleepers(2))  // the banner and the close limit
    #expect(h.alertPath().isEmpty)
    #expect(question.closes == 0)

    h.router.screenPresentationDisappeared(question.id)
    await h.router.settle()
    #expect(h.alertPath() == Self.delivered)
    #expect(h.router.selectedSection == .alerts)
  }

  @Test func laterRouteWinsOverAConfirmedSwitchStillWaitingForItsQuestion() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=first&server=\(RouterFixtures.bID)")
    let question = show(h.router)
    h.router.confirmSwitch()
    #expect(await h.until { h.router.banner != nil })

    h.router.open(URL(string: "pulse://open/settings/detail")!, origin: .inApp(operatorInitiated: true))
    #expect(h.router.selectedSection != .settings)  // held until the question has left
    h.router.screenPresentationDisappeared(question.id)
    await h.router.settle()
    #expect(h.router.selectedSection == .settings)
    #expect(h.router.paths[.settings].count == 1)
  }

  @Test func questionThatNeverLeavesDoesNotLoseTheConfirmedSwitch() async throws {
    let h = RouterHarness()
    await h.open("pulse://open/alert?id=held&server=\(RouterFixtures.bID)")
    _ = show(h.router)
    h.router.confirmSwitch()
    #expect(await h.clock.waitForSleepers(2))
    await h.clock.advance(by: ShellTiming.presentationCloseLimit)
    #expect(await h.until { h.alertPath() == Self.delivered })
  }

  /// The router's own question and failure alert close for a route like a screen's dialogs.
  @Test func routersOwnDialogsCloseForRoutes() throws {
    let text = try SourceTree.read("Packages/PulseApp/Sources/AppShell/Root/RootView.swift")
    #expect(text.contains(".closesForAppRoutes(isPresented: alertPresented)"))
    #expect(text.contains(".closesForAppRoutes(isPresented: switchQuestionPresented)"))
  }

  @Test func sheetThatNeverLeavesDoesNotLoseTheRoute() async throws {
    let h = RouterHarness()
    _ = show(h.router)
    await h.open(Self.alertLink)
    #expect(await h.clock.waitForSleepers(1))
    await h.clock.advance(by: ShellTiming.presentationCloseLimit)
    #expect(await h.until { h.alertPath() == Self.delivered })
    #expect(await h.until { !h.router.isClosingScreenPresentations })
  }

  @Test func sheetClosedByTheOperatorChangesNothing() async throws {
    let h = RouterHarness()
    let sheet = show(h.router)
    h.router.screenPresentationDisappeared(sheet.id)
    #expect(!h.router.isClosingScreenPresentations)
    h.router.closeScreenPresentations()
    #expect(!h.router.isClosingScreenPresentations)
    await h.open(Self.alertLink)
    #expect(h.alertPath() == Self.delivered)
  }

  @Test func featureSheetWaitsUntilTheScreensOwnHasLeft() async throws {
    let h = RouterHarness()
    let sheet = show(h.router)
    h.router.closeScreenPresentations()
    #expect(sheet.closes == 1)
    #expect(h.router.isClosingScreenPresentations)
    h.router.screenPresentationDisappeared(sheet.id)
    await h.router.settle()
    #expect(!h.router.isClosingScreenPresentations)
  }

  /// Every sheet and dialog of a section or detail closes for a route. One that does not covers the screen a tap opens.
  @Test func everyScreenPresentationClosesForRoutes() throws {
    let presentation = /\.(sheet|alert|confirmationDialog|popover|fullScreenCover)\(\s*(Text\(|item:|isPresented:)/
    var found = 0
    for module in ["Monitoring", "Settings", "Diagnostics", "Glance", "Notifications"] {
      for file in try SourceTree.swiftFiles(under: "Packages/PulseApp/Sources/\(module)") {
        // The notification sheets are presented over the tab shell and hold routes instead.
        if file.path.hasSuffix("Views/PairingSheet.swift") { continue }
        let count = file.text.matches(of: presentation).count
        found += count
        #expect(file.text.matches(of: /\.closesForAppRoutes\(/).count == count, "\(file.path)")
      }
    }
    #expect(found >= 10)
  }
}
