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

  /// Cuts the primary mock's connections as soon as it receives a request for `operation`, while its reply is still held.
  /// Start this before the launch, whose own waits can outlast the hold.
  /// - Returns: a task that yields whether the request came within a minute.
  func disconnect(on operation: ContractOperation) -> Task<Bool, any Error> {
    let mock = primary
    return Task.detached {
      let deadline = ContinuousClock.now + .seconds(60)
      while ContinuousClock.now < deadline {
        if try await mock.recordedRequests().contains(where: { $0.operation == operation }) {
          try await mock.apply(.unreachable)
          return true
        }
        try await Task.sleep(for: .milliseconds(50))
      }
      return false
    }
  }

  /// Waits (no fixed sleep) until `mock` has recorded a request for the push `operation` with `status`, or with any
  /// status when `status` is `nil`. Records are redacted by the mock, so they carry no credential or token.
  /// - Returns: the first matching record, or `nil` when `timeout` passes first.
  /// - Throws: `MockServerError` from `recordedRequests()` (for example `.stopped`).
  func waitForPush(_ operation: ContractOperation, status: Int? = nil, on mock: (any MockControlling)? = nil,
                   timeout: TimeInterval) async throws -> MockRequestRecord? {
    let target = mock ?? primary
    let deadline = ContinuousClock.now + .seconds(timeout)
    while ContinuousClock.now < deadline {
      let match = try await target.recordedRequests().first { record in
        record.operation == operation && (status.map { record.status == $0 } ?? true)
      }
      if let match { return match }
      await Task.yield()
    }
    return nil
  }

  /// Forwards `setPushCapability(_:)` to `mock`, or to every started mock when `mock` is `nil`, in start order.
  func setPushCapability(_ enabled: Bool, on mock: (any MockControlling)? = nil) async throws {
    for target in mock.map({ [$0] }) ?? mocks { try await target.setPushCapability(enabled) }
  }

  /// Forwards `setDeviceRevoked(_:)` the same way.
  func setDeviceRevoked(_ revoked: Bool, on mock: (any MockControlling)? = nil) async throws {
    for target in mock.map({ [$0] }) ?? mocks { try await target.setDeviceRevoked(revoked) }
  }

  /// Forwards `select(scenario:for:)` to `mock`, or to every started mock when `mock` is `nil`, in start order.
  /// Stops at the first throw and rethrows it (`MockServerError`).
  func select(scenario: String, for operation: MockOperation,
              on mock: (any MockControlling)? = nil) async throws {
    for target in mock.map({ [$0] }) ?? mocks { try await target.select(scenario: scenario, for: operation) }
  }

  /// Forwards `overrideBody(_:for:)` the same way; a `nil` body clears the override.
  func overrideBody(_ body: Data?, for operation: MockOperation,
                    on mock: (any MockControlling)? = nil) async throws {
    for target in mock.map({ [$0] }) ?? mocks { try await target.overrideBody(body, for: operation) }
  }
}
