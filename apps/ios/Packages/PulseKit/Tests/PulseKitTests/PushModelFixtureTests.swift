import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// Push models against the contract fixtures (through `contract/index.json`), plus request-validation unit cases.
@Suite("Push models and request validation")
struct PushModelFixtureTests {
  static let token = String(repeating: "A", count: 22)

  @Test("The display name is trimmed before it is stored and sent")
  func nameTrimmed() throws {
    let r = try PairingRedeemRequest(validatingToken: Self.token, displayName: "  Example iPhone \n")
    #expect(r.displayName == "Example iPhone")
    #expect(r.token == Self.token)
  }

  @Test("Empty and whitespace-only names are rejected", arguments: ["", " ", " \n\t "])
  func emptyName(_ name: String) {
    #expect(throws: PushRequestValidationError.displayName) {
      try PairingRedeemRequest(validatingToken: Self.token, displayName: name)
    }
  }

  @Test("Letters, numbers and the literal punctuation are accepted")
  func acceptedName() throws {
    let r = try PairingRedeemRequest(validatingToken: Self.token, displayName: "Example’s (2) #1")
    #expect(r.displayName == "Example’s (2) #1")
  }

  @Test("Names outside the class are rejected, including a decomposed accent",
        arguments: ["Example iPhone!", "📱", "e\u{301}"])
  func rejectedName(_ name: String) {
    #expect(throws: PushRequestValidationError.displayName) {
      try PairingRedeemRequest(validatingToken: Self.token, displayName: name)
    }
  }

  @Test("A name over 64 UTF-8 bytes is rejected; 64 bytes is accepted")
  func nameLength() throws {
    _ = try PairingRedeemRequest(validatingToken: Self.token, displayName: String(repeating: "a", count: 64))
    #expect(throws: PushRequestValidationError.displayName) {
      try PairingRedeemRequest(validatingToken: Self.token, displayName: String(repeating: "a", count: 65))
    }
  }

  @Test("The token is not trimmed: a trailing newline is a format error",
        arguments: [token + "\n", " " + token, String(repeating: "A", count: 21), token + "A", ""])
  func tokenFormat(_ token: String) {
    #expect(throws: PushRequestValidationError.tokenFormat) {
      try PairingRedeemRequest(validatingToken: token, displayName: "Example iPhone")
    }
  }

  @Test("The token is checked before the name")
  func tokenCheckedFirst() {
    #expect(throws: PushRequestValidationError.tokenFormat) {
      try PairingRedeemRequest(validatingToken: "bad", displayName: "")
    }
  }

  @Test("A 32-byte token renders as 64 lowercase hex digits")
  func hexOfZeroToken() throws {
    let r = try DeviceRegistrationRequest(apnsToken: Data(count: 32), environment: .sandbox, preferences: .defaults)
    #expect(r.apnsToken == String(repeating: "0", count: 64))
    #expect(r.environment == .sandbox)
    #expect(r.preferences == .defaults)
  }

  @Test("Token byte counts: 32 and 100 accepted, 31 and 101 rejected",
        arguments: [(31, false), (32, true), (100, true), (101, false), (0, false)])
  func tokenSizes(_ count: Int, _ accepted: Bool) {
    let result = Result { () throws(PushRequestValidationError) in
      try DeviceRegistrationRequest(apnsToken: Data(count: count), environment: .production, preferences: .defaults)
    }
    switch result {
    case .success: #expect(accepted)
    case .failure(let e): #expect(!accepted); #expect(e == .apnsToken)
    }
  }

  @Test("Hex input is lowercased before validation")
  func hexLowercased() throws {
    let upper = String(repeating: "AB", count: 32)
    let r = try DeviceRegistrationRequest(validatingHex: upper, environment: .sandbox, preferences: .defaults)
    #expect(r.apnsToken == String(repeating: "ab", count: 32))
  }

  @Test("lowercaseHex renders every byte as two lowercase digits")
  func lowercaseHex() {
    #expect(PushRequestEncoding.lowercaseHex(Data([0x00, 0x0F, 0xA0, 0xFF])) == "000fa0ff")
    #expect(PushRequestEncoding.lowercaseHex(Data()) == "")
  }

  @Test("Request bodies encode exactly the contract members, keys sorted")
  func encodedMembers() throws {
    let redeem = try PairingRedeemRequest(validatingToken: Self.token, displayName: "Example iPhone")
    let redeemBody = try #require(PushRequestEncoding.encode(redeem))
    #expect(String(decoding: redeemBody, as: UTF8.self)
              == "{\"displayName\":\"Example iPhone\",\"token\":\"\(Self.token)\"}")
    let device = try DeviceRegistrationRequest(apnsToken: Data(count: 32), environment: .sandbox,
                                               preferences: NotificationPreferences(critical: true, warning: false, info: true))
    let deviceBody = try #require(PushRequestEncoding.encode(device))
    let object = try #require(try JSONSerialization.jsonObject(with: deviceBody) as? [String: Any])
    #expect(Set(object.keys) == ["apnsToken", "environment", "preferences"])
    #expect(object["environment"] as? String == "sandbox")
    #expect(PushRequestEncoding.size(of: device) == PushRequestEncoding.encode(device)?.count)
  }

  @Test("NotificationPreferences.defaults is all on")
  func defaults() {
    #expect(NotificationPreferences.defaults == NotificationPreferences(critical: true, warning: true, info: true))
  }

  @Test("DeviceID validates on init and on decode, and encodes its raw string")
  func deviceID() throws {
    #expect(DeviceID(validating: "dev_AAAAAAAAAAA")?.rawValue == "dev_AAAAAAAAAAA")
    #expect(DeviceID(validating: "dev_AAAAAAAAAAA\n") == nil)
    #expect(DeviceID(validating: "dev_AAAAAAAAAA") == nil)
    let decoded = try JSONDecoder().decode([DeviceID].self, from: Data("[\"dev_AAAAAAAAAAA\"]".utf8))
    #expect(decoded.first?.description == "dev_AAAAAAAAAAA")
    #expect(String(decoding: try JSONEncoder().encode(decoded), as: UTF8.self) == "[\"dev_AAAAAAAAAAA\"]")
    do {
      _ = try JSONDecoder().decode([DeviceID].self, from: Data("[\"dev_secretvalue!\"]".utf8))
      Issue.record("an invalid device id decoded")
    } catch let DecodingError.dataCorrupted(context) {
      #expect(!context.debugDescription.contains("secretvalue"))
    }
  }

  @Test("PairingRedemption rejects a response whose fields fail their patterns")
  func redemptionValidation() throws {
    let good = String(repeating: "A", count: 43)
    func response(_ credential: String, _ id: String) throws -> PairingRedeemResponse {
      try JSONDecoder().decode(PairingRedeemResponse.self,
                               from: Data("{\"credential\":\"\(credential)\",\"deviceId\":\"\(id)\"}".utf8))
    }
    #expect(PairingRedemption(validating: try response(good, "dev_AAAAAAAAAAA")) != nil)
    #expect(PairingRedemption(validating: try response(good + "A", "dev_AAAAAAAAAAA")) == nil)
    #expect(PairingRedemption(validating: try response(good, "dev_AAA")) == nil)
  }

  // MARK: Contract fixtures

  static func entries(_ group: String) throws -> [FixtureEntry] {
    try FixtureCatalog.entries().filter { $0.group == group }
  }

  @Test("Every push fixture group is present and non-empty", .tags(.fixtures),
        arguments: ["push-pairing", "push-device", "push-payload"])
  func groupPresent(_ group: String) throws {
    let entries = try Self.entries(group)
    #expect(!entries.isEmpty)
    #expect(entries.allSatisfy { $0.operation == entries.first?.operation })
  }

  @Test("Each push-pairing fixture matches its expectation", .tags(.fixtures), arguments: try entries("push-pairing"))
  func pairing(_ entry: FixtureEntry) throws {
    #expect(entry.operation == ContractOperation.pairingRedeem.rawValue)
    #expect(try FixtureDecoderRegistry.check(entry, in: try FixtureCatalog.locate()) == .verified)
  }

  @Test("Each push-device fixture matches its expectation", .tags(.fixtures), arguments: try entries("push-device"))
  func device(_ entry: FixtureEntry) throws {
    #expect(entry.operation == ContractOperation.deviceRegister.rawValue)
    #expect(try FixtureDecoderRegistry.check(entry, in: try FixtureCatalog.locate()) == .verified)
  }

  @Test("Each push-payload fixture decodes", .tags(.fixtures), arguments: try entries("push-payload"))
  func payload(_ entry: FixtureEntry) throws {
    #expect(entry.kind == .known(.payload))
    #expect(try FixtureDecoderRegistry.check(entry, in: try FixtureCatalog.locate()) == .verified)
    let payload = try JSONDecoder().decode(PushPayload.self, from: try FixtureCatalog.locate().data(for: entry))
    #expect(payload.pulse != nil)
  }

  @Test("unknown-enum-push-environment is a request fixture and is rejected client-side", .tags(.fixtures))
  func unknownEnvironmentRequestRejected() throws {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.deviceRegister.rawValue, kind: .request,
                                  scenario: "unknown-enum-push-environment")
    #expect(entry.expect == .reject)
    let object = try #require(try JSONSerialization.jsonObject(with: try catalog.data(for: entry)) as? [String: Any])
    let environment = try #require(object["environment"] as? String)
    #expect(PushEnvironment(rawValue: environment) == nil)
    #expect(try FixtureDecoderRegistry.check(entry, in: catalog) == .verified)
  }

  @Test("A registration response with an unknown environment decodes as .unknown, not an error", .tags(.fixtures))
  func unknownEnvironmentResponseTolerated() throws {
    var object = try ClientTestSupport.object("fixtures/push-device/registered.json")
    #expect(object["environment"] as? String == PushEnvironment.production.rawValue)
    object["environment"] = "future-value"
    let response = try JSONDecoder().decode(DeviceRegistrationResponse.self, from: try ClientTestSupport.serialise(object))
    #expect(response.environment.known == nil)
    #expect(response.environment.rawValue == "future-value")
    #expect(PushLimits.isDeviceID(response.deviceId))
  }

  /// The payload group of each `unknown-enum-*` payload fixture and the type that must decode `.unknown`.
  static let payloadUnknownGroups: [String: ObjectIdentifier] = [
    "push-alert-status": ObjectIdentifier(PushAlertStatus.self), "push-category": ObjectIdentifier(PushCategory.self),
    "push-interruption-level": ObjectIdentifier(PushInterruptionLevel.self),
    "push-kind": ObjectIdentifier(PushKind.self), "push-severity": ObjectIdentifier(PushSeverity.self),
    "push-target-screen": ObjectIdentifier(PushTargetScreen.self),
  ]

  @Test("The six payload unknown-enum fixtures each carry exactly one unknown value of their group", .tags(.fixtures))
  func payloadUnknownEnums() throws {
    let catalog = try FixtureCatalog.locate()
    let entries = try Self.entries("push-payload").filter { $0.scenario.hasPrefix(UnknownEnumProbe.prefix) }
    #expect(Set(entries.map { String($0.scenario.dropFirst(UnknownEnumProbe.prefix.count)) })
              == Set(Self.payloadUnknownGroups.keys))
    for entry in entries {
      let group = String(entry.scenario.dropFirst(UnknownEnumProbe.prefix.count))
      let payload = try JSONDecoder().decode(PushPayload.self, from: try catalog.data(for: entry))
      var unknowns: [ObjectIdentifier] = []
      Self.collectUnknown(payload, into: &unknowns)
      #expect(unknowns == [Self.payloadUnknownGroups[group]].compactMap { $0 }, "\(entry)")
      #expect(UnknownEnumProbe.groups[group] == Self.payloadUnknownGroups[group], "\(entry)")
    }
  }

  /// Like `UnknownEnumProbe.collectUnknown`, but keeps every occurrence so a count can be asserted.
  static func collectUnknown(_ value: Any, into found: inout [ObjectIdentifier]) {
    if let probe = value as? any OpenEnumProbe {
      if probe.probeIsUnknown { found.append(probe.probeKnownType) }
      return
    }
    for child in Mirror(reflecting: value).children { collectUnknown(child.value, into: &found) }
  }
}
