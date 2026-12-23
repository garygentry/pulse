import UIKit
import XCTest

/// Driving the Debug widget gallery: launching it in a device appearance, choosing a family and a variant, and
/// scrolling its column. Shared by the accessibility audits and the screenshots.
@MainActor
enum WidgetGalleryUI {
  /// Launches the gallery, again if the app still draws the previous appearance: the device can apply a change late.
  /// Set the device appearance before calling.
  static func launch(_ config: LaunchConfiguration, dark: Bool) -> XCUIApplication {
    var config = config
    config.widgetGallery = true
    var app = XCUIApplication()
    for _ in 1...3 {
      app = AppLauncher.launch(config)
      XCTAssertTrue(app.element("gallery.root").waitForExistence(timeout: 15), "the gallery root is missing")
      if drawsDark(app) == dark { return app }
    }
    XCTFail("the app never drew the \(dark ? "dark" : "light") appearance")
    return app
  }

  /// Selects `family` in `variant` and waits for its first cell.
  static func select(family: String, variant: String, app: XCUIApplication) {
    for id in ["gallery.family.\(family)", "gallery.variant.\(variant)"] {
      let option = app.buttons[id]
      XCTAssertTrue(option.waitForExistence(timeout: 5), "missing option \(id)")
      option.tap()
    }
    XCTAssertTrue(app.element(cellID(family, WidgetGalleryUITests.states[0], variant)).waitForExistence(timeout: 5),
                  "the first \(family) cell is missing")
  }

  static func cellID(_ family: String, _ state: String, _ variant: String) -> String {
    "gallery.\(family).\(state).\(variant)"
  }

  /// The part of the gallery column on screen, without the home indicator's strip, where the system fades content.
  static func viewport(_ app: XCUIApplication) -> CGRect {
    let column = app.element("gallery.root").frame.intersection(app.frame)
    return CGRect(x: column.minX, y: column.minY, width: column.width, height: column.height - 34)
  }

  /// The frame of every state's cell, by state, read from one snapshot.
  static func cellFrames(_ family: String, _ variant: String, app: XCUIApplication) throws -> [String: CGRect] {
    var frames: [String: CGRect] = [:]
    var queue: [any XCUIElementSnapshot] = [try app.snapshot()]
    while let element = queue.popLast() {
      queue += element.children
      if let state = WidgetGalleryUITests.states.first(where: { cellID(family, $0, variant) == element.identifier }) {
        frames[state] = element.frame
      }
    }
    return frames
  }

  /// Scrolls the content under `area` up by `distance` points (down when negative), at most about one page. The drag
  /// is slow and holds at the end, so the content stops where the finger does; one shorter than 20 points would not
  /// scroll.
  static func drag(by distance: CGFloat, in area: CGRect, app: XCUIApplication) {
    let limit = area.height - 40
    var distance = min(max(distance, -limit), limit)
    if abs(distance) < 20 { distance = distance < 0 ? -20 : 20 }
    let start = app.coordinate(withNormalizedOffset: .zero)
      .withOffset(CGVector(dx: area.minX + 8, dy: distance > 0 ? area.maxY - 20 : area.minY + 20))
    start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.4)
  }

  /// Whether the app's background is dark, sampled beside the navigation title.
  static func drawsDark(_ app: XCUIApplication) -> Bool {
    let bar = app.navigationBars.firstMatch.frame
    let image = app.screenshot().image
    var pixel: UInt8 = 0
    let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                            space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
    let sample = CGRect(x: 12 * image.scale, y: bar.midY * image.scale, width: 4, height: 4)
    if let crop = image.cgImage?.cropping(to: sample) {
      context?.draw(crop, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    }
    return pixel < 128
  }
}
