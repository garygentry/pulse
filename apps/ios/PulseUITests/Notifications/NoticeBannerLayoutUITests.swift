import XCTest

/// The notice banner at the largest accessibility text size: a long message (the old-server warning) scrolls inside
/// the banner, so its Dismiss button and the tab bar stay on screen and usable.
final class NoticeBannerLayoutUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 180
  }

  @MainActor
  func testOldServerWarningKeepsDismissAndTabBarOnScreenAtAX5() async throws {
    // Moves push away from an unreachable server (posting the warning banner) and then reaches Settings through the
    // tab bar, which already fails if the banner pushed the tab bar off screen.
    let (app, _) = try await NotificationsScreens.open(.warning, in: self, contentSize: .ax5)
    let screen = app.windows.firstMatch.frame
    XCTAssertTrue(app.element(Identifiers.noticeBanner(tone: "warn")).exists, "the warning banner is not shown")

    let dismiss = app.buttons[Identifiers.noticeDismiss]
    XCTAssertTrue(dismiss.waitForExistence(timeout: 5), "the banner has no Dismiss")
    XCTAssertTrue(screen.contains(dismiss.frame), "Dismiss is off screen: \(dismiss.frame) in \(screen)")

    let tabBar = app.tabBars.firstMatch
    XCTAssertTrue(tabBar.exists, "the tab bar is missing")
    XCTAssertTrue(screen.contains(tabBar.frame), "the tab bar is off screen: \(tabBar.frame) in \(screen)")
    let banner = app.element(Identifiers.noticeBanner)
    XCTAssertLessThanOrEqual(banner.frame.maxY, screen.height * 0.45,
                             "the banner takes too much of the screen: \(banner.frame) in \(screen)")
    let overview = try app.sectionTab("overview")

    dismiss.tap()
    XCTAssertTrue(app.element(Identifiers.noticeBanner(tone: "warn")).waitForNonExistence(timeout: 5),
                  "Dismiss did not remove the banner")
    overview.tap()
    XCTAssertTrue(app.element(Identifiers.overviewRoot).waitForExistence(timeout: 5), "the Overview is not shown")
  }
}
