import Foundation
import PulseKit
import Testing
@testable import GlanceCore

@Suite struct WriteDenialCodingTests {
  static let allDenials: [WriteDenial] =
    DeviceWriteDenialCode.allCases.map { .server(.known($0)) }
    + [.server(.unknown("future-code"))]
    + MutationRefusalReason.allCases.map { .refused($0) }
    + [.credentialNotReceived, .crossOrigin, .proxyRefused, .unsupported, .notPushServer]

  @Test func plainStringsAreStable() {
    #expect(WriteDenial.credentialNotReceived.stableString == "credential-not-received")
    #expect(WriteDenial.crossOrigin.stableString == "cross-origin")
    #expect(WriteDenial.proxyRefused.stableString == "proxy-refused")
    #expect(WriteDenial.unsupported.stableString == "unsupported")
    #expect(WriteDenial.notPushServer.stableString == "not-push-server")
    #expect(WriteDenial.server(.known(.noTrustedIdentity)).stableString == "server:no-trusted-identity")
    #expect(WriteDenial.refused(.untrustedIdentity).stableString == "refused:untrusted-identity")
  }

  @Test(arguments: allDenials)
  func roundTripsThroughStableString(_ denial: WriteDenial) {
    #expect(WriteDenial(stableString: denial.stableString) == denial)
  }

  @Test(arguments: allDenials)
  func roundTripsThroughJSONAsASingleString(_ denial: WriteDenial) throws {
    let data = try JSONEncoder().encode(denial)
    let text = try #require(String(data: data, encoding: .utf8))
    let expected = String(data: try JSONEncoder().encode(denial.stableString), encoding: .utf8)
    #expect(text == expected)
    #expect(try JSONDecoder().decode(WriteDenial.self, from: data) == denial)
  }

  @Test func unknownServerCodeIsKept() {
    #expect(WriteDenial(stableString: "server:brand-new") == .server(.unknown("brand-new")))
  }

  @Test func unknownRefusalReasonBecomesInternal() {
    #expect(WriteDenial(stableString: "refused:brand-new") == .refused(.internal))
  }

  @Test(arguments: ["", "something-else", "Unsupported", "server", "refused"])
  func anyOtherStringIsAnUnknownServerCode(_ raw: String) {
    #expect(WriteDenial(stableString: raw) == .server(.unknown(raw)))
  }

  @Test func decodingANumberThrows() {
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(WriteDenial.self, from: Data("42".utf8))
    }
  }

  @Test func hintRoundTripsThroughJSON() throws {
    let hint = DeviceWriteHint(
      ack: true, silence: false, denial: .server(.known(.capabilityFalse)),
      at: Date(timeIntervalSince1970: 1_700_000_000))
    let data = try JSONEncoder().encode(hint)
    #expect(try JSONDecoder().decode(DeviceWriteHint.self, from: data) == hint)
  }

  @Test func unknownHintAllowsNothing() {
    let at = Date(timeIntervalSince1970: 1_700_000_000)
    #expect(DeviceWriteHint.unknown(at: at) == DeviceWriteHint(ack: false, silence: false, denial: .unsupported, at: at))
  }
}
