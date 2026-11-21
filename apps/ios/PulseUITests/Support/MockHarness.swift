import Foundation
import XCTest
import PulseKit
import PulseMock

/// Starts one or more in-process mocks for a test and stops them at teardown. Tests drive a mock only through
/// `any MockControlling` (PulseMock's public protocol); lifecycle and request-log clearing are harness methods, so
/// swapping the mock's host for a separate process stays local to this file.
@MainActor
final class MockHarness {
  let mocks: [any MockControlling]
  var primary: any MockControlling { mocks[0] }
  /// The in-process servers behind `mocks`, kept for the harness-only helpers below.
  private let servers: [MockServer]

  private init(servers: [MockServer]) {
    self.servers = servers
    self.mocks = servers
  }

  /// Starts `count` mocks on OS-chosen ports, each with `condition`, and registers teardown on `testCase`.
  static func start(_ testCase: XCTestCase, count: Int = 1, condition: MockCondition = .normal,
                    configuration: MockServer.Configuration = .init()) async throws -> MockHarness {
    var started: [MockServer] = []
    for _ in 0..<count {
      started.append(try await MockServer.start(condition: condition, configuration: configuration))
    }
    let servers = started
    testCase.addTeardownBlock { for server in servers { await server.stop() } }
    return MockHarness(servers: servers)
  }

  /// Harness-only helper (not part of `MockControlling`): clears every mock's request log.
  func clearRecordedRequests() {
    for server in servers { server.clearRequests() }
  }

  /// Waits (no fixed sleep) until `mock` has received a request for `operation`.
  /// - Returns: the first matching record, or `nil` when `timeout` passes first.
  /// - Throws: `MockServerError` from `recordedRequests()` (for example `.stopped`).
  func waitForRequest(_ operation: ContractOperation, on mock: (any MockControlling)? = nil,
                      timeout: TimeInterval) async throws -> MockRequestRecord? {
    let target = mock ?? primary
    let deadline = ContinuousClock.now + .seconds(timeout)
    while ContinuousClock.now < deadline {
      if let record = try await target.recordedRequests().first(where: { $0.operation == operation }) {
        return record
      }
      await Task.yield()
    }
    return nil
  }
}
