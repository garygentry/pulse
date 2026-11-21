import XCTest
import PulseKit
import PulseMock

/// A cold launch with a saved server leaves the loading state within 2 s of the server answering the handshake.
final class LaunchPerformanceTests: XCTestCase {
  /// The budget from the handshake answer to a non-loading connection state.
  private static let budget: Duration = .seconds(2)
  /// The runner observes the app through accessibility snapshots, which adds up to this much to the measurement.
  private static let snapshotTolerance: Duration = .milliseconds(500)
  /// The texts the home shows while the connection is still loading.
  private static let loadingTexts: Set<String> = [StateText.connecting, StateText.serverStarting]

  override func setUp() {
    continueAfterFailure = false
    executionTimeAllowance = 120
  }

  @MainActor
  func testColdLaunchLeavesLoadingWithinBudget() async throws {
    let harness = try await MockHarness.start(self)
    let mock = harness.primary

    // 1. Save the server through the normal debug path and wait for live.
    var configuration = LaunchConfiguration(mockServers: [mock.baseURL])
    let first = AppLauncher.launch(configuration)
    let firstState = first.element(Identifiers.homeState)
    XCTAssertTrue(firstState.waitForExistence(timeout: 15), "the home's connection state is missing")
    try await expectLabel(firstState, equals: StateText.live, timeout: 15)
    first.terminate()

    // 2. Cold relaunch with the saved server kept. The mock argument stays because the transport allowance needs
    //    it; the add is then a duplicate.
    harness.clearRecordedRequests()
    configuration.resetState = false
    let app = AppLauncher.launch(configuration)

    // 3. The mock answers at once, so the first handshake's arrival is the moment it is answered.
    let session = try await harness.waitForRequest(.session, timeout: 15)
    let t0 = try XCTUnwrap(session, "the relaunch sent no GET /api/session").receivedAt

    // 4. The first non-loading state, seen from the runner on the same clock.
    let state = app.element(Identifiers.homeState)
    let deadline = ContinuousClock.now + .seconds(15)
    var t1: ContinuousClock.Instant?
    var seen = ""
    while ContinuousClock.now < deadline {
      if state.exists {
        seen = state.label
        if !seen.isEmpty, !Self.loadingTexts.contains(seen) {
          t1 = .now
          break
        }
      }
      await Task.yield()
    }
    let left = try XCTUnwrap(t1, "the home stayed loading ('\(seen)') after the handshake")
    XCTAssertEqual(seen, StateText.live, "the cold launch settled on '\(seen)', not live")

    // 5. Within the budget plus the snapshot tolerance.
    let elapsed = t0.duration(to: left)
    let measured = XCTAttachment(string: "handshake answered → '\(seen)' in \(elapsed)")
    measured.name = "cold-launch-to-state"
    measured.lifetime = .keepAlways
    add(measured)
    XCTAssertLessThanOrEqual(elapsed, Self.budget + Self.snapshotTolerance,
                             "the cold launch took \(elapsed) to leave loading")
  }
}
