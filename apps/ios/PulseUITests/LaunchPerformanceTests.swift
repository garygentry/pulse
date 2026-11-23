import XCTest
import PulseKit
import PulseMock

/// A cold launch with a saved server leaves the loading state within 2 s of the server answering the handshake.
final class LaunchPerformanceTests: XCTestCase {
  /// The budget from the handshake answer to a non-loading connection state.
  private static let budget: Duration = .seconds(2)
  /// The runner observes the app through accessibility snapshots, which adds up to this much to the measurement.
  private static let snapshotTolerance: Duration = .milliseconds(500)
  /// The state texts the chrome names once the connection has left loading. The chrome's label is "<nickname>" with
  /// no state yet, then contains the state text, so leaving loading is the first label that contains one of these.
  private static let settledTexts: [String] = [
    StateText.live, StateText.stale, StateText.unreachable, StateText.certificate, StateText.unhealthy,
    StateText.incompatibleUpdateApp, StateText.incompatibleUpdateServer,
  ]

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
    let firstState = first.element(Identifiers.chromeServer)
    XCTAssertTrue(firstState.waitForExistence(timeout: 15), "the chrome's server button is missing")
    try await expectAttribute(firstState, NSPredicate(format: "label CONTAINS %@", StateText.live), timeout: 15,
                              description: "contain '\(StateText.live)'")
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
    let state = app.element(Identifiers.chromeServer)
    let deadline = ContinuousClock.now + .seconds(15)
    var t1: ContinuousClock.Instant?
    var seen = ""
    while ContinuousClock.now < deadline {
      if state.exists {
        seen = state.label
        if Self.settledTexts.contains(where: { seen.contains($0) }) {
          t1 = .now
          break
        }
      }
      await Task.yield()
    }
    let left = try XCTUnwrap(t1, "the chrome stayed loading ('\(seen)') after the handshake")
    XCTAssertTrue(seen.contains(StateText.live), "the cold launch settled on '\(seen)', not live")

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
