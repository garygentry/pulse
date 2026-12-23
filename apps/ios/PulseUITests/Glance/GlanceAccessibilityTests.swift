import UIKit
import XCTest

/// Runs the system accessibility audit on the Debug widget gallery, the audit host for the widget views: one test per
/// gallery family (the Control Center label is the `controlLabel` family), each at the default text size and at AX5,
/// in light and in dark. One audit judges only what is on screen, so each run pages through the gallery until every
/// state's cell was audited while wholly visible.
///
/// The audit follows the rules of `AccessibilityAuditTests`: the Dynamic Type probe is skipped because the text size is
/// pinned by launch argument, and the clipping check is skipped at the default size because the AX5 audit checks the
/// largest size directly. Accepted issues come only from `AuditAllowlist`.
@MainActor
final class GlanceAccessibilityTests: XCTestCase {
  private var appearanceBefore: XCUIDevice.Appearance?

  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 600
  }

  override func tearDown() async throws {
    if let appearanceBefore { XCUIDevice.shared.appearance = appearanceBefore }
    appearanceBefore = nil
  }

  // MARK: Widget gallery

  func testGallery_systemSmall() throws { try auditGallery("systemSmall") }
  func testGallery_systemMedium() throws { try auditGallery("systemMedium") }
  func testGallery_systemLarge() throws { try auditGallery("systemLarge") }
  func testGallery_accessoryCircular() throws { try auditGallery("accessoryCircular") }
  func testGallery_accessoryRectangular() throws { try auditGallery("accessoryRectangular") }
  func testGallery_accessoryInline() throws { try auditGallery("accessoryInline") }
  func testGallery_standBy() throws { try auditGallery("standBy") }
  func testGallery_controlLabel() throws { try auditGallery("controlLabel") }

  /// Audits `family` at both text sizes in light and dark, then fails once with every issue of the four audits.
  private func auditGallery(_ family: String) throws {
    var found: [String] = []
    for size in [LaunchConfiguration.ContentSize.standard, .ax5] {
      for (variant, appearance) in [("light", XCUIDevice.Appearance.light), ("dark", .dark)] {
        // Set before the launch: a running app can take a long time to redraw in a new device appearance.
        useAppearance(appearance)
        let app = launchGallery(size, dark: appearance == .dark)
        select("gallery.family.\(family)", app: app)
        select("gallery.variant.\(variant)", app: app)
        XCTAssertTrue(cell(family, WidgetGalleryUITests.states[0], variant, app: app).waitForExistence(timeout: 5),
                      "the first \(family) cell is missing")
        if family == "systemSmall" { assertAgeAndStaleness(variant: variant, app: app) }
        found += try auditEveryState(family, variant: variant, size: size, app: app)
      }
    }
    XCTAssertTrue(found.isEmpty, "\(found.count) audit issue(s):\n" + found.joined(separator: "\n"))
  }

  /// Launches the gallery, again if the app still draws the previous appearance: the device can apply the change late.
  private func launchGallery(_ size: LaunchConfiguration.ContentSize, dark: Bool) -> XCUIApplication {
    var app = XCUIApplication()
    for _ in 1...3 {
      app = AppLauncher.launch(LaunchConfiguration(contentSize: size, widgetGallery: true))
      XCTAssertTrue(app.descendants(matching: .any)["gallery.root"].waitForExistence(timeout: 15),
                    "the gallery root is missing")
      if drawsDark(app) == dark { return app }
    }
    XCTFail("the app never drew the \(dark ? "dark" : "light") appearance")
    return app
  }

  /// VoiceOver must read how old the data is, and that it is stale when it is.
  private func assertAgeAndStaleness(variant: String, app: XCUIApplication) {
    let stale = cell("systemSmall", "stale", variant, app: app).label
    XCTAssertTrue(stale.contains("Stale"), "the stale cell does not say it is stale: \(stale)")
    XCTAssertTrue(stale.contains("45 minutes ago"), "the stale cell does not read its age: \(stale)")
    let current = cell("systemSmall", "currentFiring", variant, app: app).label
    XCTAssertTrue(current.contains("Data from now"), "the current cell does not read its age: \(current)")
    XCTAssertFalse(current.contains("Stale"), "the current cell reads as stale: \(current)")
  }

  /// Audits the gallery column page by page until every state's cell was wholly on screen in one of the audits, and
  /// returns the issues. An issue inside a cell that is cut off by the edge of the column is left to the page that
  /// shows the cell whole, so no cell goes unaudited and none is judged by its visible part.
  private func auditEveryState(_ family: String, variant: String, size: LaunchConfiguration.ContentSize,
                               app: XCUIApplication) throws -> [String] {
    let column = app.descendants(matching: .any)["gallery.root"].frame.intersection(app.frame)
    // The home indicator's strip, where the system fades content.
    let viewport = CGRect(x: column.minX, y: column.minY, width: column.width, height: column.height - 34)
    var pending = WidgetGalleryUITests.states
    var found: [String] = []
    for page in 1...40 where !pending.isEmpty {
      let frames = try cellFrames(family, variant, app: app)
      // A tall cell also has to be about centred, which puts its neighbours off screen.
      let whole = frames.filter {
        viewport.contains($0.value) && ($0.value.height < 300 || abs($0.value.midY - viewport.midY) < 100)
      }
      if !whole.keys.allSatisfy({ !pending.contains($0) }) {
        found += try audit(app, name: "gallery \(family) \(variant) \(size) page \(page)", contentSize: size,
                           cells: frames.map { (cellID(family, $0.key, variant), $0.value) }, viewport: viewport)
        pending.removeAll { whole[$0] != nil }
      }
      guard let next = pending.first, let frame = frames[next] else { continue }
      // Bring the next cell near the top, or a tall one to the middle. Drag slowly and hold at the end, so the column
      // stops where the finger does; a drag shorter than 20 points would not scroll.
      let top = viewport.minY + (frame.height > 300 ? (viewport.height - frame.height) / 2 : 12)
      let limit = viewport.height - 40
      var distance = min(max(frame.minY - top, -limit), limit)
      if abs(distance) < 20 { distance = distance < 0 ? -20 : 20 }
      let start = app.coordinate(withNormalizedOffset: .zero)
        .withOffset(CGVector(dx: viewport.maxX - 6, dy: distance > 0 ? viewport.maxY - 20 : viewport.minY + 20))
      start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: -distance)),
                  withVelocity: XCUIGestureVelocity(400), thenHoldForDuration: 0.4)
    }
    XCTAssertTrue(pending.isEmpty, "\(family) \(variant) \(size): never wholly on screen: \(pending)")
    return found
  }

  /// The frame of every state's cell, by state, read from one snapshot.
  private func cellFrames(_ family: String, _ variant: String, app: XCUIApplication) throws -> [String: CGRect] {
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

  // MARK: Helpers

  private func cell(_ family: String, _ state: String, _ variant: String, app: XCUIApplication) -> XCUIElement {
    app.descendants(matching: .any)[cellID(family, state, variant)]
  }

  private func cellID(_ family: String, _ state: String, _ variant: String) -> String {
    "gallery.\(family).\(state).\(variant)"
  }

  private func select(_ id: String, app: XCUIApplication) {
    let option = app.buttons[id]
    XCTAssertTrue(option.waitForExistence(timeout: 5), "missing option \(id)")
    option.tap()
  }

  /// Sets the device appearance; `tearDown` restores the one the test started with.
  private func useAppearance(_ appearance: XCUIDevice.Appearance) {
    if appearanceBefore == nil { appearanceBefore = XCUIDevice.shared.appearance }
    XCUIDevice.shared.appearance = appearance
  }

  /// Whether the app's background is dark, sampled beside the navigation title.
  private func drawsDark(_ app: XCUIApplication) -> Bool {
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

  /// Audits the current screen and returns every issue `AuditAllowlist` does not cover. The screenshot is kept when
  /// there is one.
  private func audit(_ app: XCUIApplication, name: String, contentSize: LaunchConfiguration.ContentSize,
                     cells: [(id: String, frame: CGRect)], viewport: CGRect) throws -> [String] {
    var types = XCUIAccessibilityAuditType.all.subtracting(.dynamicType)
    if contentSize == .standard { types.subtract(.textClipped) }
    var accepted = AuditAllowlist.entries
    if contentSize == .ax5 { accepted += AuditAllowlist.galleryAccessoryClipping }
    var found: [String] = []
    try app.performAccessibilityAudit(for: types) { issue in
      // The audit reports a text inside a cell without the cell's identifier: name the cell by where the text is.
      let frame = issue.element?.frame
      let cell = frame.flatMap { frame in cells.first { $0.frame.contains(CGPoint(x: frame.midX, y: frame.midY)) } }
      if let cell, !viewport.contains(cell.frame) { return true }
      let identifier = cell?.id ?? issue.element?.identifier
      if accepted.contains(where: { $0.type == issue.auditType && $0.identifier == identifier }) { return true }
      let element = issue.element.map { "id='\($0.identifier)' label='\($0.label)' frame=\($0.frame)" }
      found.append("\(name): \(identifier ?? "?") [\(issue.auditType.rawValue)] \(issue.compactDescription): "
                   + "\(issue.detailedDescription) — \(element ?? "no element")")
      return true
    }
    if !found.isEmpty {
      let shot = XCTAttachment(screenshot: app.screenshot())
      shot.name = "audit-\(name)"
      shot.lifetime = .keepAlways
      add(shot)
    }
    return found
  }
}

extension AuditAllowlist {
  /// Clipped text in the circular and inline accessory cells of the widget gallery, consulted only at AX5. One entry
  /// per exact cell identifier.
  @MainActor
  static let galleryAccessoryClipping: [(identifier: String, type: XCUIAccessibilityAuditType, reason: String)] =
    ["accessoryInline", "accessoryCircular"].flatMap { family in
      WidgetGalleryUITests.states.flatMap { state in
        WidgetGalleryUITests.variants.map { variant in
          ("gallery.\(family).\(state).\(variant)", .textClipped,
           "WidgetKit caps Dynamic Type for accessory families, so the real widget never renders at AX5; the gallery "
           + "cell keeps the family's fixed size at the app's text size, which the text may outgrow.")
        }
      }
    }
}
