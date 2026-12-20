import Foundation
import PulseKit

/// Builds the `GET /api/session` body from the push and write switches and the request's `X-Pulse-Device`. Pure.
///
/// - Push off and no device block: the typical fixture bytes, unchanged.
/// - Push on: the push-capable session, whose `contract.capabilities` adds `live-activity`, and `writes` unless the
///   write mode is `.unsupported`.
/// - At least one `X-Pulse-Device` field, a mode other than `.denied(.headerDropped)` and the device block not omitted
///   (`setDeviceBlockOmitted`): a `device` block (`device`).
///
/// Any body other than the untouched typical one is re-serialised with sorted keys.
enum MockSession {
  static func body(
    request: HTTPRequest, push: PushSwitches, mode: MockWriteMode, fixtures: MockFixtureSet,
    deviceBlockOmitted: Bool = false, sessionDenial: DeviceWriteDenialCode? = nil
  ) -> Data {
    let typical = fixtures.typical[.session]?.data ?? Data()
    let header = request.headers.values("x-pulse-device")
    let addsDevice = !header.isEmpty && mode != .denied(.headerDropped) && !deviceBlockOmitted
    guard push.capability || addsDevice else { return typical }

    let base = push.capability ? fixtures.push.pushCapableSession : typical
    guard var object = (try? JSONSerialization.jsonObject(with: base)) as? [String: Any] else { return base }
    if push.capability, var contract = object["contract"] as? [String: Any] {
      var capabilities = Set(contract["capabilities"] as? [String] ?? [])
      capabilities.insert(KnownCapability.liveActivity)
      if mode != .unsupported { capabilities.insert(KnownCapability.writes) }
      contract["capabilities"] = capabilities.sorted()
      object["contract"] = contract
    }
    if addsDevice {
      object["device"] = device(
        header: header, push: push, mode: mode, id: fixtures.push.deviceID, sessionDenial: sessionDenial)
    }
    return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
      ?? base
  }

  /// The `device` block for the `X-Pulse-Device` field values. The first matching row answers:
  ///
  /// | Condition | recognised | writes | denial |
  /// |---|---|---|---|
  /// | header repeated or malformed, or revoked | false (id null) | false/false | `device-unrecognised` |
  /// | `sessionDenial` set (control route) | false for `device-unrecognised`/`push-inactive`, else true | false/false | `sessionDenial` |
  /// | push off | false (id null) | false/false | `push-inactive` |
  /// | `.unsupported` | true | false/false | `capability-false` |
  /// | `.denied(.refused(.untrustedIdentity))` | true | false/false | `no-trusted-identity` |
  /// | `.denied(.refused(.capabilityFalse))` | true | false/false | `capability-false` |
  /// | `.denied(.refused(.writePathDegraded))` | true | false/false | `write-path-degraded` |
  /// | `.denied(.refused(.deviceUnauthorized))` | false (id null) | false/false | `device-unrecognised` |
  /// | anything else (`.available`, `.denied(.proxy)`, other refusals) | true | true/true | null |
  ///
  /// The "anything else" row advertises writes that the mutation route then refuses, as a proxy or a server fault
  /// would.
  static func device(
    header: [String], push: PushSwitches, mode: MockWriteMode, id: String?,
    sessionDenial: DeviceWriteDenialCode? = nil
  ) -> [String: Any] {
    func block(recognised: Bool, writes: Bool, denial: DeviceWriteDenialCode?) -> [String: Any] {
      [
        "recognised": recognised,
        "id": recognised ? (id.map { $0 as Any } ?? NSNull()) : NSNull(),
        "writes": ["ack": writes, "silence": writes],
        "denial": denial.map { $0.rawValue as Any } ?? NSNull(),
      ]
    }
    let unrecognised = block(recognised: false, writes: false, denial: .deviceUnrecognised)
    guard header.count == 1, let value = header.first, PushRouter.isCredential(Substring(value)), !push.revoked else {
      return unrecognised
    }
    if let code = sessionDenial {
      switch code {
      case .deviceUnrecognised: return unrecognised
      case .pushInactive: return block(recognised: false, writes: false, denial: .pushInactive)
      case .authModeNone, .noTrustedIdentity, .writePathDegraded, .capabilityFalse:
        return block(recognised: true, writes: false, denial: code)
      }
    }
    guard push.capability else { return block(recognised: false, writes: false, denial: .pushInactive) }
    switch mode {
    case .unsupported, .denied(.refused(.capabilityFalse)):
      return block(recognised: true, writes: false, denial: .capabilityFalse)
    case .denied(.refused(.untrustedIdentity)):
      return block(recognised: true, writes: false, denial: .noTrustedIdentity)
    case .denied(.refused(.writePathDegraded)):
      return block(recognised: true, writes: false, denial: .writePathDegraded)
    case .denied(.refused(.deviceUnauthorized)):
      return unrecognised
    default:
      return block(recognised: true, writes: true, denial: nil)
    }
  }
}
