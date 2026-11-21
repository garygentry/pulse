import XCTest

/// Element queries shared by the UI suites.
extension XCUIApplication {
  /// Any element with `identifier`.
  func element(_ identifier: String) -> XCUIElement {
    descendants(matching: .any)[identifier]
  }

  /// A section's tab-bar button. SwiftUI does not always carry a `Tab`'s identifier onto the tab-bar button, so the
  /// section's tab title (AppShell `section.*`, unique in the tab bar) also matches.
  func sectionTab(_ section: String, file: StaticString = #filePath, line: UInt = #line) throws -> XCUIElement {
    let titles = ["overview": "Overview", "alerts": "Alerts", "estate": "Estate", "timeline": "Timeline",
                  "settings": "Settings"]
    let title = try XCTUnwrap(titles[section], "unknown section \(section)", file: file, line: line)
    let button = tabBars.buttons
      .matching(NSPredicate(format: "identifier == %@ OR label == %@", Identifiers.tab(section), title)).firstMatch
    XCTAssertTrue(button.waitForExistence(timeout: 5), "no tab for \(section)", file: file, line: line)
    return button
  }

  /// The saved-server row (Settings list or switcher) whose address names `port`. Mock ports are ephemeral
  /// five-digit ports, so two mocks never collide on a prefix.
  func serverRows(port: Int) -> XCUIElementQuery {
    descendants(matching: .any).matching(NSPredicate(
      format: "identifier BEGINSWITH %@ AND label CONTAINS %@", Identifiers.serverRowPrefix, "127.0.0.1:\(port)"))
  }

  /// Every saved-server row currently in the hierarchy.
  var allServerRows: XCUIElementQuery {
    descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", Identifiers.serverRowPrefix))
  }

  /// Swipes the frontmost scroll view up until `element` is hittable, at most `attempts` times.
  @discardableResult
  func scrollTo(_ element: XCUIElement, attempts: Int = 8) -> Bool {
    for _ in 0..<attempts {
      if element.exists && element.isHittable { return true }
      swipeUp()
    }
    return element.exists && element.isHittable
  }
}

extension URL {
  /// The port of a mock's base URL.
  var mockPort: Int { port ?? 0 }
}
