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

extension XCUIElement {
  /// The names of the element's accessibility custom actions (VoiceOver's Actions rotor).
  ///
  /// XCUITest has no public query for custom actions, and snapshots leave them out, so this asks XCTest's device
  /// accessibility interface for the element's custom-actions attribute. It returns `nil` when that interface is not
  /// available (for example after an Xcode change), so the caller fails instead of passing silently.
  @MainActor
  func accessibilityCustomActionNames() throws -> [String]? {
    let snapshot = try self.snapshot() as AnyObject
    guard let axElement = snapshot.value(forKey: "accessibilityElement") as AnyObject?,
          let interface = XCUIDevice.shared.value(forKey: "accessibilityInterface") as AnyObject? else { return nil }
    let selector = NSSelectorFromString("attributesForElement:attributes:error:")
    guard interface.responds(to: selector), let implementation = interface.method(for: selector) else { return nil }
    typealias Fetch = @convention(c) (AnyObject, Selector, AnyObject, NSArray,
                                      UnsafeMutablePointer<NSError?>?) -> NSDictionary?
    let fetch = unsafeBitCast(implementation, to: Fetch.self)
    let attribute = "XC_kAXXCAttributeCustomActions"
    var error: NSError?
    guard let values = fetch(interface, selector, axElement, [attribute] as NSArray, &error) else { return nil }
    guard let actions = values[attribute] as? [[String: Any]] else { return [] }
    return actions.compactMap { $0["CustomActionName"] as? String }
  }
}
