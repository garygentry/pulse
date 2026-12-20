import XCTest

/// The Debug widget gallery shows a cell for every family × state, and every variant can be selected.
@MainActor
final class WidgetGalleryUITests: XCTestCase {
  /// Raw values of `GalleryFamily`, `GalleryState` and `GalleryVariant` (UI tests cannot import GlanceWidgetsUI).
  static let families = ["systemSmall", "systemMedium", "systemLarge", "accessoryCircular", "accessoryRectangular",
                         "accessoryInline", "standBy", "controlLabel"]
  static let states = ["notSetUp", "serverRemoved", "loading", "incompatible", "unreachableNoData",
                       "unreachableWithData", "alertDataNotCurrent", "stale", "currentAllClear", "currentFiring",
                       "currentOverflow"]
  static let variants = ["light", "dark", "tinted", "standByNight"]

  override func setUp() {
    continueAfterFailure = false
  }

  func testGalleryShowsEveryCell() {
    let app = AppLauncher.launch(LaunchConfiguration(widgetGallery: true))
    let root = app.descendants(matching: .any)["gallery.root"]
    XCTAssertTrue(root.waitForExistence(timeout: 15), "the gallery root is missing")

    for family in Self.families {
      select("gallery.family.\(family)", app: app)
      for state in Self.states {
        let id = "gallery.\(family).\(state).light"
        XCTAssertTrue(reveal(id, in: root, app: app), "missing cell \(id)")
      }
    }

    select("gallery.family.systemSmall", app: app)
    for variant in Self.variants {
      select("gallery.variant.\(variant)", app: app)
      let id = "gallery.systemSmall.currentFiring.\(variant)"
      XCTAssertTrue(reveal(id, in: root, app: app), "missing cell \(id)")
    }
  }

  /// Taps the option `id` (the selectors wrap, so every option is on screen).
  private func select(_ id: String, app: XCUIApplication) {
    let option = app.buttons[id]
    XCTAssertTrue(option.waitForExistence(timeout: 5), "missing option \(id)")
    option.tap()
  }

  /// Whether cell `id` exists, scrolling the gallery column down (then back up) to find it.
  private func reveal(_ id: String, in root: XCUIElement, app: XCUIApplication) -> Bool {
    let cell = app.descendants(matching: .any)[id]
    if cell.waitForExistence(timeout: 3) { return true }
    for _ in 0..<12 {
      root.swipeUp()
      if cell.exists { return true }
    }
    for _ in 0..<24 {
      root.swipeDown()
      if cell.exists { return true }
    }
    return false
  }
}
