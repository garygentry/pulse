import Foundation
import PulseKit

/// Body of `POST /__mock/writes`. Served only when `Configuration.controlRoutes` is true (`pulse-mock --control`, or a
/// UI test that starts the in-process mock with it). Developer tooling; never shipped and not in the contract.
public struct MockWritesControl: Codable, Sendable, Equatable {
  /// `"available"`, `"denied"`, `"omit-device"`, or nil to leave availability unchanged.
  public var availability: String?
  /// A `DeviceWriteDenialCode` raw value; required when `availability == "denied"`.
  public var reason: String?
  /// 0...60000; nil leaves latency unchanged.
  public var latencyMs: Int?

  public init(availability: String?, reason: String?, latencyMs: Int?) {
    self.availability = availability
    self.reason = reason
    self.latencyMs = latencyMs
  }
}

/// A validated `MockWritesControl`.
struct MockWritesPlan: Sendable, Hashable {
  enum Availability: Sendable, Hashable {
    case available
    case denied(DeviceWriteDenialCode)
    case omitDevice
  }

  var availability: Availability?
  var latency: Duration?

  /// Applies the plan to the write switches, in the order the setters would run:
  /// - `available`: device block not omitted, no denial, writes available.
  /// - `denied(code)`: device block not omitted, writes denied as `mode(for: code)`, and the session's `device` block
  ///   reports `code`.
  /// - `omitDevice`: the session omits its `device` block even when `X-Pulse-Device` was sent.
  /// - `latency`: every mutation response is delayed by it (`.zero` clears).
  func apply(to writes: inout WriteSwitches) {
    switch availability {
    case nil: break
    case .available:
      writes.deviceBlockOmitted = false
      writes.sessionDenial = nil
      writes.mode = .available
    case .denied(let code):
      writes.deviceBlockOmitted = false
      writes.mode = MockWritesPlan.mode(for: code)
      writes.sessionDenial = code
    case .omitDevice:
      writes.deviceBlockOmitted = true
    }
    if let latency { writes.latency = latency }
  }

  /// The write mode a denial code stands for on the mutation routes: the refusal the server answers a phone write
  /// with while its session reports `code`. No `default`: a new code fails to compile until it has a row.
  static func mode(for code: DeviceWriteDenialCode) -> MockWriteMode {
    switch code {
    case .deviceUnrecognised, .pushInactive: .denied(.refused(.deviceUnauthorized))
    case .authModeNone, .capabilityFalse: .denied(.refused(.capabilityFalse))
    case .noTrustedIdentity: .denied(.refused(.untrustedIdentity))
    case .writePathDegraded: .denied(.refused(.writePathDegraded))
    }
  }
}

/// Answers `/__mock/*` paths. Pure: no I/O and no locks.
enum MockControlRouter {
  /// The one control path.
  static let writesPath = "/__mock/writes"
  /// The control path prefix; every other path under it is unknown.
  static let prefix = "/__mock/"
  /// The largest accepted control body.
  static let maxBodyBytes = 1024
  /// The latency bounds, in milliseconds.
  static let latencyRange = 0...60_000

  /// What a control request asks for.
  enum Outcome: Sendable, Hashable {
    /// An unknown path, or control routes are off: answered like any unknown route.
    case notFound
    /// `/__mock/writes` with a method other than `POST`.
    case methodNotAllowed
    /// The body failed validation: `400 {"error":"invalid-control"}`.
    case invalid
    /// Apply and answer `204`.
    case apply(MockWritesPlan)
  }

  /// `nil` when `request` is not a control path (normal routing applies).
  static func outcome(for request: HTTPRequest, enabled: Bool) -> Outcome? {
    let path = request.rawPath
    guard path.hasPrefix(prefix) else { return nil }
    guard enabled, path == writesPath else { return .notFound }
    guard request.method == "POST" else { return .methodNotAllowed }
    guard let plan = plan(request.body) else { return .invalid }
    return .apply(plan)
  }

  /// Decodes and validates a control body. `nil` for anything invalid.
  static func plan(_ body: Data) -> MockWritesPlan? {
    guard body.count <= maxBodyBytes,
      let control = try? JSONDecoder().decode(MockWritesControl.self, from: body)
    else { return nil }
    var plan = MockWritesPlan()
    switch control.availability {
    case nil: break
    case "available": plan.availability = .available
    case "omit-device": plan.availability = .omitDevice
    case "denied":
      guard let raw = control.reason, let code = DeviceWriteDenialCode(rawValue: raw) else { return nil }
      plan.availability = .denied(code)
    default: return nil
    }
    // A reason only makes sense with `denied`; an unknown one is refused whatever the availability.
    if control.availability != "denied", let raw = control.reason, DeviceWriteDenialCode(rawValue: raw) == nil {
      return nil
    }
    if let ms = control.latencyMs {
      guard latencyRange.contains(ms) else { return nil }
      plan.latency = .milliseconds(ms)
    }
    return plan
  }

  /// The response for an outcome other than `.notFound` (which the caller answers with the unknown-route fixture).
  static func response(for outcome: Outcome) -> HTTPResponse {
    switch outcome {
    case .notFound:
      HTTPResponse(status: 404, headers: [("Cache-Control", "no-store")], body: Data())
    case .methodNotAllowed:
      HTTPResponse(status: 405, headers: [("Allow", "POST")], body: Data())
    case .invalid:
      HTTPResponse(
        status: 400, headers: [("Content-Type", MockRouter.jsonContentType), ("Cache-Control", "no-store")],
        body: Data(#"{"error":"invalid-control"}"#.utf8))
    case .apply:
      HTTPResponse(status: 204, headers: [("Cache-Control", "no-store")], body: Data())
    }
  }
}
