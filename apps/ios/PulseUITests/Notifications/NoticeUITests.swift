import XCTest
import PulseKit
import PulseMock

/// The notice host (REQ-STAT-04): a revocation found on refresh shows the danger notice, and Dismiss removes it for
/// good; a warn notice stays up while the operator moves between tabs.
final class NoticeUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// The device revoked on the server: the next registration retry is answered 401 and `notice.banner.danger`
  /// appears. `notice.dismiss` removes it, and another activation does not bring it back.
  ///
  /// A fresh seeded `on` pairing is never refreshed on activation, so the 401 would not be seen. The state is
  /// reached as in the lifecycle suite: seeded `refreshOverdue`, the launch refresh failing with a server error,
  /// revocation turned on, then background and activate so the retry meets the 401.
  @MainActor
  func testRevokedNoticeDismissedForGood() async throws {
    let (app, _) = try await NotificationsScreens.open(.removedNotice, in: self, contentSize: .standard)
    let notice = app.element(Identifiers.noticeBanner(tone: "danger"))
    XCTAssertTrue(notice.exists, "no danger notice after the revocation")

    let dismiss = app.buttons[Identifiers.noticeDismiss]
    XCTAssertTrue(dismiss.waitForExistence(timeout: 5), "the notice has no Dismiss")
    dismiss.tap()
    XCTAssertTrue(notice.waitForNonExistence(timeout: 5), "Dismiss did not remove the notice")

    NotificationsScreens.backgroundAndActivate(app)
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 10), "the Overview is not shown")
    XCTAssertFalse(notice.waitForExistence(timeout: 3), "the dismissed notice came back after activation")
    XCTAssertFalse(app.element(Identifiers.noticeBanner).exists, "a notice is shown after activation")
  }

  /// A move away from an unreachable server posts the old-server warning (`notice.banner.warn`). It is never
  /// auto-dismissed, so it stays on screen on every tab.
  @MainActor
  func testWarnNoticePersistsAcrossTabs() async throws {
    let (app, _) = try await NotificationsScreens.open(.warning, in: self, contentSize: .standard)
    let notice = app.element(Identifiers.noticeBanner(tone: "warn"))
    XCTAssertTrue(notice.exists, "no warn notice after the move")

    for section in ["overview", "alerts", "estate", "timeline", "settings", "overview"] {
      let tab = try app.sectionTab(section)
      tab.tap()
      MonitoringUI.expectMatch(tab, NSPredicate(format: "selected == true"), timeout: 5)
      XCTAssertTrue(notice.exists, "the warn notice is gone on the \(section) tab")
    }
    // Still the same notice: it has not been replaced or dismissed on the way.
    XCTAssertTrue(app.buttons[Identifiers.noticeDismiss].exists, "the warn notice lost its Dismiss")
  }
}
