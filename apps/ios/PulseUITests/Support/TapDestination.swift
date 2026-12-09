import XCTest

/// Where an alert notification tap may legitimately land. Landing on the Alerts tab or Overview is never one of them.
enum TapDestination {
  /// `title` is the fixture's `aps.alert.title` (for example "ExampleHostDown" for `firing-critical`); the live
  /// detail must show it in `alertDetail.name`.
  case alertDetail(fingerprint: String, title: String)
  case payloadOnly(label: PayloadOnlyLabelID)

  /// The payload-only sheet's label identifiers (Notifications, `Views/PayloadOnlySheet.swift`).
  enum PayloadOnlyLabelID: String {
    case unreachable = "payloadOnly.label.unreachable"
    case noLongerConnected = "payloadOnly.label.noLongerConnected"
  }

  /// The element that proves the destination: the alert-detail root, or the payload-only label.
  @MainActor
  func element(in app: XCUIApplication) -> XCUIElement {
    switch self {
    case .alertDetail: app.descendants(matching: .any)[Identifiers.alertDetailRoot]
    case .payloadOnly(let label): app.descendants(matching: .any)[label.rawValue]
    }
  }
}

extension XCTestCase {
  /// Asserts the destination by accessibility identifier within `timeout`, and that the forbidden fallback is absent:
  /// alert detail must be live (not "No longer active") and show `title`; a payload-only "Server unreachable" sheet
  /// must not be labelled "No longer connected".
  @MainActor
  func assertLanded(on destination: TapDestination, in app: XCUIApplication, timeout: TimeInterval,
                    file: StaticString = #filePath, line: UInt = #line) {
    let element = destination.element(in: app)
    XCTAssertTrue(element.waitForExistence(timeout: timeout),
                  "tap did not reach \(destination)", file: file, line: line)
    switch destination {
    case .alertDetail(_, let title):
      // The detail is live, not the "No longer active" fallback, and it shows the tapped alert.
      XCTAssertFalse(app.descendants(matching: .any)[Identifiers.alertDetailNoLongerActive].exists,
                     "alert detail is not live", file: file, line: line)
      let name = app.descendants(matching: .any)[Identifiers.alertDetailName]
      XCTAssertTrue(name.waitForExistence(timeout: timeout), file: file, line: line)
      XCTAssertTrue(name.label.contains(title), "detail shows \(name.label), expected \(title)",
                    file: file, line: line)
    case .payloadOnly(.unreachable):
      XCTAssertFalse(app.descendants(matching: .any)[TapDestination.PayloadOnlyLabelID.noLongerConnected.rawValue]
                       .exists, file: file, line: line)
    case .payloadOnly(.noLongerConnected):
      break
    }
  }
}
