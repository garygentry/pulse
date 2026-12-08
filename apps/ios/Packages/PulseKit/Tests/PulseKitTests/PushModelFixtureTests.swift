import Foundation
import Testing
@testable import PulseKit

/// Push model unit cases. Contract-fixture suites over the push groups are added alongside the push operations.
@Suite("Push request validation")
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
}
