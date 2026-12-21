import XCTest
import PulseKit
import PulseMock

/// The Diagnostics contributions: with push on, the Notifications group (`diagnostics.notifications`) comes after the
/// built-in read-failures group, and the Glance group (`diagnostics.glance.header`) after Notifications.
final class DiagnosticsUITests: XCTestCase {
  override func setUp() async throws {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  /// Seeded on, Settings › Diagnostics: the read-failures header, then the Notifications header, in scroll order.
  @MainActor
  func testNotificationsGroupOrder() async throws {
    let harness = try await MockHarness.start(self, configuration: .init(pushCapability: true))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
    }
    // The group shows once the pairing is located; wait for the Settings status first.
    try NotificationsScreens.settingsNotifications(app)
    NotificationsScreens.expectStatus(app, "on")

    let row = app.element(Identifiers.settingsDiagnosticsRow)
    XCTAssertTrue(app.scrollTo(row), "Settings has no Diagnostics row")
    row.tap()
    XCTAssertTrue(app.element(Identifiers.diagnosticsRoot).waitForExistence(timeout: 5), "Diagnostics is not shown")

    NotificationsScreens.assertScrollOrder(app, [
      (Identifiers.diagnosticsReadFailures, app.element(Identifiers.diagnosticsReadFailures)),
      (Identifiers.diagnosticsNotifications, app.element(Identifiers.diagnosticsNotifications)),
      (Identifiers.diagnosticsGlanceHeader, app.element(Identifiers.diagnosticsGlanceHeader)),
    ])
    XCTAssertTrue(MonitoringUI.reveal(app, Identifiers.diagnosticsNotifications("state")).exists,
                  "the Notifications group has no registration state row")
  }

  // MARK: Glance

  /// A push server with writes available: its row reads Acknowledge and Silence available.
  @MainActor
  func testGlanceAvailabilityRows() async throws {
    let (_, app) = try await launchPushServer(writes: "available")
    let row = try openGlanceServerRow(app)
    MonitoringUI.expectMatch(row, Self.labelContains("Acknowledge: available"), timeout: 20)
    MonitoringUI.expectMatch(row, Self.labelContains("Silence: available"))
  }

  /// The proxy drops the device header (the mock omits the session `device` block): the row names the header.
  @MainActor
  func testGlanceCredentialNotReceivedCopy() async throws {
    // `omit-device` only drops the `device` block, so the mock starts with writes advertised.
    let (_, app) = try await launchPushServer(writes: "denied:credential-not-received", mockWrites: .available)
    let row = try openGlanceServerRow(app)
    MonitoringUI.expectMatch(row, Self.labelContains(
      "The server didn't receive this iPhone's pairing; check that the proxy forwards X-Pulse-Device"), timeout: 20)
    MonitoringUI.expectMatch(row, Self.labelContains("Acknowledge: unavailable"))
  }

  /// Acknowledge from alert detail, then Diagnostics shows the last write.
  @MainActor
  func testGlanceLastWriteAfterAcknowledge() async throws {
    let (_, app) = try await launchPushServer(writes: "available")
    try MonitoringUI.openAlertDetail(app, fingerprint: MonitoringScreens.hostDown)
    MonitoringUI.reveal(app, "glance.write.ack").tap()
    MonitoringUI.expect(app, "glance.write.ack.status", timeout: 10)

    try openGlanceDiagnostics(app)
    let row = MonitoringUI.reveal(app, Identifiers.diagnosticsGlanceLastWrite)
    MonitoringUI.expectMatch(row, Self.labelContains("Acknowledge on \(MonitoringScreens.hostDown)"))
    MonitoringUI.expectMatch(row, Self.labelContains("Applied"))
  }

  /// Follow an alert (synthetic activity token), then Diagnostics lists it.
  @MainActor
  func testGlanceFollowRow() async throws {
    let (_, app) = try await launchPushServer(writes: "available")
    try MonitoringUI.openAlertDetail(app, fingerprint: MonitoringScreens.hostDown)
    MonitoringUI.reveal(app, "glance.follow").tap()
    MonitoringUI.expect(app, "glance.following", timeout: 15)

    try openGlanceDiagnostics(app)
    let row = MonitoringUI.reveal(app, Identifiers.diagnosticsGlanceFollow(MonitoringScreens.hostDown))
    MonitoringUI.expectMatch(row, Self.labelContains(MonitoringScreens.hostDown))
  }

  /// A widget refresh record seeded into the app group: Diagnostics shows its row within the 5 s reload.
  @MainActor
  func testGlanceWidgetRow() async throws {
    let (_, app) = try await launchPushServer(writes: "available")
    try GlanceGroupSeed.writeHomeRecord(after: self)

    try openGlanceDiagnostics(app)
    let id = Identifiers.diagnosticsGlanceWidget(kind: GlanceGroupSeed.homeKind, selection: "active")
    let row = app.element(id)
    for _ in 0..<15 where !(row.exists && row.isHittable) {
      _ = row.waitForExistence(timeout: 1)
      if !row.exists { app.swipeUp() }
    }
    MonitoringUI.reveal(app, id)
    MonitoringUI.expectMatch(row, Self.labelContains("Active server"))
    MonitoringUI.expectMatch(row, Self.labelContains("Current"))
  }

  /// No push server, no `writes`/`live-activity` capability and no widget record: no Glance group.
  @MainActor
  func testGlanceGroupHiddenWithoutWritesOrRecords() async throws {
    try GlanceGroupSeed.removeHomeRecord()
    let harness = try await MockHarness.start(self)
    let app = try await MonitoringUI.launchLive(harness)
    try MonitoringUI.openDiagnosticsReadFailures(app)
    for _ in 0..<6 { app.swipeUp() }
    XCTAssertFalse(app.element(Identifiers.diagnosticsGlanceHeader).exists, "the Glance group is shown")
  }

  // MARK: Helpers

  /// One mock (push, control routes, starting in `mockWrites`) paired as the push server, with
  /// `-PulseDebugWrites <writes>`.
  @MainActor
  private func launchPushServer(writes: String, mockWrites: MockWriteMode = .unsupported) async throws
    -> (MockHarness, XCUIApplication) {
    let harness = try await MockHarness.start(
      self, configuration: .init(controlRoutes: true, pushCapability: true, writes: mockWrites))
    NotificationsScreens.clearPushState(after: self, using: harness)
    let app = try await MonitoringUI.launchLive(harness) { config in
      config.seedPushStatus = "on"
      config.stubAPNsToken = NotificationsUI.placeholderAPNsToken
      config.stubNotificationPermission = "granted"
      config.debugWrites = [writes]
    }
    return (harness, app)
  }

  /// Shows Settings › Diagnostics and scrolls to the Glance header.
  @MainActor
  private func openGlanceDiagnostics(_ app: XCUIApplication) throws {
    try MonitoringUI.openDiagnosticsReadFailures(app)
    MonitoringUI.reveal(app, Identifiers.diagnosticsGlanceHeader)
  }

  /// Opens Diagnostics and returns the (only) saved server's Glance row.
  @MainActor
  private func openGlanceServerRow(_ app: XCUIApplication) throws -> XCUIElement {
    try openGlanceDiagnostics(app)
    let row = MonitoringUI.elements(app, prefix: Identifiers.diagnosticsGlanceServerPrefix).firstMatch
    return MonitoringUI.reveal(app, row, named: Identifiers.diagnosticsGlanceServerPrefix)
  }

  private static func labelContains(_ text: String) -> NSPredicate { NSPredicate(format: "label CONTAINS %@", text) }
}

/// Seeds widget refresh records into the simulator's app-group container. WidgetKit never runs the timeline provider
/// of a widget that is not placed, so a UI test writes the record the widget extension would write.
///
/// The runner shares the simulator's data directory with the app: the group container is found under
/// `SIMULATOR_SHARED_RESOURCES_DIRECTORY/Containers/Shared/AppGroup` by its container-manager metadata, unless
/// `PULSE_SIM_GROUP_PATH` names it.
enum GlanceGroupSeed {
  static let group = "group.com.example.pulse"
  static let homeKind = "PulseHomeWidget"

  /// The group container, or nil when the runner cannot see it.
  static func containerURL() -> URL? {
    let environment = ProcessInfo.processInfo.environment
    if let path = environment["PULSE_SIM_GROUP_PATH"], path.hasPrefix("/") { return URL(fileURLWithPath: path) }
    guard let shared = environment["SIMULATOR_SHARED_RESOURCES_DIRECTORY"] else { return nil }
    let groups = URL(fileURLWithPath: shared).appending(path: "Containers/Shared/AppGroup")
    let candidates = (try? FileManager.default.contentsOfDirectory(at: groups, includingPropertiesForKeys: nil)) ?? []
    return candidates.first { directory in
      let metadata = directory.appending(path: ".com.apple.mobile_container_manager.metadata.plist")
      guard let data = try? Data(contentsOf: metadata),
            let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
      else { return false }
      return plist["MCMMetadataIdentifier"] as? String == group
    }
  }

  static func homeRecordURL() throws -> URL {
    let container = try XCTUnwrap(containerURL(), "the runner cannot reach the \(group) container")
    return container.appending(path: "glance/widget-refresh/\(homeKind).json")
  }

  /// Writes a valid `WidgetRefreshRecord` (format 1, sorted keys, seconds since 1970) for the Home widget showing
  /// the active server as current, and removes it at teardown.
  static func writeHomeRecord(after testCase: XCTestCase) throws {
    let url = try homeRecordURL()
    let now = Int(Date().timeIntervalSince1970)
    let json = """
      {"entries":[{"dataFetchedAt":\(now),"lastRefreshAt":\(now),"lastState":"current","selection":{"active":{}}}],\
      "formatVersion":1,"kind":"\(homeKind)"}
      """
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(json.utf8).write(to: url, options: .atomic)
    testCase.addTeardownBlock { try? removeHomeRecord() }
  }

  /// Removes the seeded Home record, if any.
  static func removeHomeRecord() throws {
    guard let container = containerURL() else { return }
    let url = container.appending(path: "glance/widget-refresh/\(homeKind).json")
    if FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) {
      try FileManager.default.removeItem(at: url)
    }
  }
}
