import XCTest

/// The glance screenshot states: the Debug widget gallery, one test per family and variant, one image per gallery
/// state, named `gallery-<family>-<state>-<variant>` with `-ax5` appended at that text size. The fixtures are fixed, so
/// two runs show the same data. Like the rest of the class, it runs only in the Screenshots plan and never compares
/// pixels.
extension ScreenshotTests {
  // MARK: Widget gallery

  @MainActor func testGallery_systemSmall_light() throws { try captureGallery(family: "systemSmall", variant: "light") }
  @MainActor func testGallery_systemSmall_dark() throws { try captureGallery(family: "systemSmall", variant: "dark") }
  @MainActor func testGallery_systemSmall_tinted() throws {
    try captureGallery(family: "systemSmall", variant: "tinted")
  }
  @MainActor func testGallery_systemSmall_standByNight() throws {
    try captureGallery(family: "systemSmall", variant: "standByNight")
  }

  @MainActor func testGallery_systemMedium_light() throws {
    try captureGallery(family: "systemMedium", variant: "light")
  }
  @MainActor func testGallery_systemMedium_dark() throws { try captureGallery(family: "systemMedium", variant: "dark") }
  @MainActor func testGallery_systemMedium_tinted() throws {
    try captureGallery(family: "systemMedium", variant: "tinted")
  }
  @MainActor func testGallery_systemMedium_standByNight() throws {
    try captureGallery(family: "systemMedium", variant: "standByNight")
  }

  @MainActor func testGallery_systemLarge_light() throws { try captureGallery(family: "systemLarge", variant: "light") }
  @MainActor func testGallery_systemLarge_dark() throws { try captureGallery(family: "systemLarge", variant: "dark") }
  @MainActor func testGallery_systemLarge_tinted() throws {
    try captureGallery(family: "systemLarge", variant: "tinted")
  }
  @MainActor func testGallery_systemLarge_standByNight() throws {
    try captureGallery(family: "systemLarge", variant: "standByNight")
  }

  @MainActor func testGallery_standBy_light() throws { try captureGallery(family: "standBy", variant: "light") }
  @MainActor func testGallery_standBy_dark() throws { try captureGallery(family: "standBy", variant: "dark") }
  @MainActor func testGallery_standBy_tinted() throws { try captureGallery(family: "standBy", variant: "tinted") }
  @MainActor func testGallery_standBy_standByNight() throws {
    try captureGallery(family: "standBy", variant: "standByNight")
  }

  @MainActor func testGallery_controlLabel_light() throws {
    try captureGallery(family: "controlLabel", variant: "light")
  }
  @MainActor func testGallery_controlLabel_dark() throws { try captureGallery(family: "controlLabel", variant: "dark") }
  @MainActor func testGallery_controlLabel_tinted() throws {
    try captureGallery(family: "controlLabel", variant: "tinted")
  }
  @MainActor func testGallery_controlLabel_standByNight() throws {
    try captureGallery(family: "controlLabel", variant: "standByNight")
  }

  @MainActor func testGallery_accessoryCircular_light() throws {
    try captureGallery(family: "accessoryCircular", variant: "light")
  }
  @MainActor func testGallery_accessoryCircular_dark() throws {
    try captureGallery(family: "accessoryCircular", variant: "dark")
  }
  @MainActor func testGallery_accessoryCircular_tinted() throws {
    try captureGallery(family: "accessoryCircular", variant: "tinted")
  }
  @MainActor func testGallery_accessoryCircular_standByNight() throws {
    try captureGallery(family: "accessoryCircular", variant: "standByNight")
  }

  @MainActor func testGallery_accessoryRectangular_light() throws {
    try captureGallery(family: "accessoryRectangular", variant: "light")
  }
  @MainActor func testGallery_accessoryRectangular_dark() throws {
    try captureGallery(family: "accessoryRectangular", variant: "dark")
  }
  @MainActor func testGallery_accessoryRectangular_tinted() throws {
    try captureGallery(family: "accessoryRectangular", variant: "tinted")
  }
  @MainActor func testGallery_accessoryRectangular_standByNight() throws {
    try captureGallery(family: "accessoryRectangular", variant: "standByNight")
  }

  @MainActor func testGallery_accessoryInline_light() throws {
    try captureGallery(family: "accessoryInline", variant: "light")
  }
  @MainActor func testGallery_accessoryInline_dark() throws {
    try captureGallery(family: "accessoryInline", variant: "dark")
  }
  @MainActor func testGallery_accessoryInline_tinted() throws {
    try captureGallery(family: "accessoryInline", variant: "tinted")
  }
  @MainActor func testGallery_accessoryInline_standByNight() throws {
    try captureGallery(family: "accessoryInline", variant: "standByNight")
  }

  // MARK: Helpers

  /// Shows `family` in `variant` and attaches one image of every state's cell.
  ///
  /// A cell's background is translucent, so the device appearance has to match the variant (light for `light`, dark for
  /// the others), whatever appearance the run was started in. It is restored afterwards.
  @MainActor
  private func captureGallery(family: String, variant: String) throws {
    executionTimeAllowance = 300
    let appearance = XCUIDevice.shared.appearance
    addTeardownBlock { @MainActor in XCUIDevice.shared.appearance = appearance }
    let isDark = variant != "light"
    XCUIDevice.shared.appearance = isDark ? .dark : .light

    let config = configuration()
    let app = WidgetGalleryUI.launch(config, dark: isDark)
    WidgetGalleryUI.select(family: family, variant: variant, app: app)

    let suffix = config.contentSize == .ax5 ? "-ax5" : ""
    var captured: [String] = []
    for state in WidgetGalleryUITests.states {
      let id = WidgetGalleryUI.cellID(family, state, variant)
      XCTAssertTrue(try scrollIntoView(state, family, variant, app: app), "\(id) was never wholly on screen")
      captureElement(app.element(id), "gallery-\(family)-\(state)-\(variant)\(suffix)")
      captured.append(state)
    }
    XCTAssertEqual(captured.count, 11, "not every gallery state was captured: \(captured)")
  }

  /// Scrolls the gallery column until the state's cell is wholly on screen, and returns whether it is.
  @MainActor
  private func scrollIntoView(_ state: String, _ family: String, _ variant: String,
                              app: XCUIApplication) throws -> Bool {
    let viewport = WidgetGalleryUI.viewport(app)
    for _ in 1...15 {
      guard let frame = try WidgetGalleryUI.cellFrames(family, variant, app: app)[state] else { return false }
      if viewport.contains(frame) { return true }
      WidgetGalleryUI.drag(by: frame.midY - viewport.midY, in: viewport, app: app)
    }
    return false
  }

  /// Attaches a screenshot of `element` alone named `name`, kept even when the test passes. Fails when the image is not
  /// the element's whole size.
  @MainActor
  private func captureElement(_ element: XCUIElement, _ name: String) {
    let screenshot = element.screenshot()
    let expected = element.frame.size
    let size = screenshot.image.size
    XCTAssertTrue(abs(size.width - expected.width) <= 1 && abs(size.height - expected.height) <= 1,
                  "\(name) is \(size), not the element's \(expected)")
    let shot = XCTAttachment(screenshot: screenshot)
    shot.name = name
    shot.lifetime = .keepAlways
    add(shot)
  }
}
