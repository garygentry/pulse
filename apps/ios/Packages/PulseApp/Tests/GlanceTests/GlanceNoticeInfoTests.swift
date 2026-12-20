import Foundation
import GlanceCore
import PulseKit
import Testing
@testable import Glance

/// `GlanceNoticeInfo` round-trips through a notice's userInfo, and every untrusted value is validated: one bad
/// field gives nil, never a trap.
@Suite struct GlanceNoticeInfoTests {
  static let fingerprint = "0000000000000001"

  static func valid() -> GlanceNoticeInfo {
    GlanceNoticeInfo(server: GlanceServerKey(UUID()), fingerprint: fingerprint, retryKey: IdempotencyKey.make(),
                     action: .silence)
  }

  /// The inner dictionary of a valid notice, for mutation.
  static func validRoot() -> [String: Any] {
    // swiftlint:disable:next force_cast
    valid().userInfo[GlanceNoticeKey.root] as! [String: Any]
  }

  @Test func roundTrip() throws {
    for action in [AlertWriteKind.ack, .silence] {
      var info = Self.valid()
      info.action = action
      let decoded = try #require(GlanceNoticeInfo(userInfo: info.userInfo))
      #expect(decoded == info)
    }
  }

  @Test func userInfoIsValidJSON() {
    #expect(JSONSerialization.isValidJSONObject(Self.valid().userInfo as NSDictionary))
  }

  /// One case per rejection rule, in rule order.
  enum Rejection: String, CaseIterable, Sendable {
    case rootNotDictionary, versionWrong, serverInvalid, fingerprintInvalid, retryKeyInvalid, actionNotAckOrSilence
  }

  static func userInfo(rejecting rule: Rejection) -> [AnyHashable: Any] {
    var root = validRoot()
    switch rule {
    case .rootNotDictionary:
      return [GlanceNoticeKey.root: "not a dictionary"]
    case .versionWrong:
      root["v"] = 2
    case .serverInvalid:
      root["server"] = "not-a-uuid"
    case .fingerprintInvalid:
      root["fingerprint"] = "000000000000000G"
    case .retryKeyInvalid:
      root["retryKey"] = "short"
    case .actionNotAckOrSilence:
      root["action"] = AlertWriteKind.removeAck.rawValue
    }
    return [GlanceNoticeKey.root: root]
  }

  @Test(arguments: Rejection.allCases)
  func rejects(_ rule: Rejection) {
    #expect(GlanceNoticeInfo(userInfo: Self.userInfo(rejecting: rule)) == nil)
  }

  @Test(arguments: ["v", "server", "fingerprint", "retryKey", "action"])
  func missingFieldRejected(_ key: String) {
    var root = Self.validRoot()
    root[key] = nil
    #expect(GlanceNoticeInfo(userInfo: [GlanceNoticeKey.root: root]) == nil)
  }

  @Test func wrongTypesRejected() {
    for (key, value) in [("v", "1"), ("server", 42), ("fingerprint", 1), ("retryKey", 7), ("action", 0)] as [(String, Any)] {
      var root = Self.validRoot()
      root[key] = value
      #expect(GlanceNoticeInfo(userInfo: [GlanceNoticeKey.root: root]) == nil, "\(key)")
    }
    #expect(GlanceNoticeInfo(userInfo: [:]) == nil)
  }

  @Test func nsNumberVersionAccepted() throws {
    var root = Self.validRoot()
    root["v"] = NSNumber(value: 1)
    #expect(GlanceNoticeInfo(userInfo: [GlanceNoticeKey.root: root]) != nil)
    // A JSON round trip delivers `v` as an NSNumber, as a delivered notification's userInfo does.
    let data = try JSONSerialization.data(withJSONObject: [GlanceNoticeKey.root: Self.validRoot()])
    let decoded = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(GlanceNoticeInfo(userInfo: decoded) != nil)
  }

  @Test func boolVersionRejected() throws {
    var root = Self.validRoot()
    root["v"] = true
    #expect(GlanceNoticeInfo(userInfo: [GlanceNoticeKey.root: root]) == nil)
    root["v"] = NSNumber(value: true)
    #expect(GlanceNoticeInfo(userInfo: [GlanceNoticeKey.root: root]) == nil)
    let data = Data(#"{"pulseGlance":{"v":true}}"#.utf8)
    let decoded = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(GlanceNoticeInfo(userInfo: decoded) == nil)
  }

  @Test func unknownExtraKeysIgnored() {
    var root = Self.validRoot()
    root["extra"] = ["nested": true]
    root["future"] = 9
    let userInfo: [AnyHashable: Any] = [GlanceNoticeKey.root: root, "pulse": ["v": 1], "aps": [:] as [String: Any]]
    let decoded = GlanceNoticeInfo(userInfo: userInfo)
    #expect(decoded != nil)
    #expect(decoded?.fingerprint == Self.fingerprint)
  }

  @Test func actionIdentifiersAndDurations() {
    #expect(GlanceActionID.allCases.map(\.rawValue) == ["PULSE_ACK", "PULSE_SILENCE_1H", "PULSE_SILENCE_4H",
                                                        "PULSE_SILENCE_24H"])
    #expect(GlanceActionID.allCases.map(\.silenceDuration) == [nil, .seconds(3_600), .seconds(14_400), .seconds(86_400)])
    #expect(GlanceActionID.allCases.map(\.writeKind) == [.ack, .silence, .silence, .silence])
    #expect(GlanceNoticeKey.root == "pulseGlance")
    #expect(GlanceNoticeKey.version == 1)
  }
}
