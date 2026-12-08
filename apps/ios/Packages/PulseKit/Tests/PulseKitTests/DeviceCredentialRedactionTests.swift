import Foundation
import Testing
@testable import PulseKit

@Suite("DeviceCredential is redacted")
struct DeviceCredentialRedactionTests {
  @Test("Every textual form is <redacted>")
  func textualForms() {
    let c = TestCredential.a
    let raw = c.revealForAuthorization()
    #expect(String(describing: c) == "<redacted>")
    #expect(String(reflecting: c) == "<redacted>")
    #expect("\(c)" == "<redacted>")
    var dumped = ""
    dump(c, to: &dumped)
    #expect(!dumped.contains(raw))
    #expect(Mirror(reflecting: c).children.isEmpty)
    #expect(!String(describing: [c]).contains(raw))
    #expect(!String(describing: Optional(c)).contains(raw))
  }

  @Test("PairingRedemption never prints the credential")
  func containers() throws {
    let raw = TestCredential.b.revealForAuthorization()
    let body = Data("{\"credential\":\"\(raw)\",\"deviceId\":\"dev_AAAAAAAAAAA\"}".utf8)
    let response = try JSONDecoder().decode(PairingRedeemResponse.self, from: body)
    let redemption = try #require(PairingRedemption(validating: response))
    #expect(redemption.credential.revealForAuthorization() == raw)
    var dumped = ""
    dump(redemption, to: &dumped)
    for text in [String(describing: redemption), String(reflecting: redemption), dumped,
                 String(describing: [redemption]), String(describing: Optional(redemption))] {
      #expect(!text.contains(raw))
    }
    #expect(String(describing: redemption).contains("dev_AAAAAAAAAAA"))
  }

  @Test("Validation", arguments: [String(repeating: "A", count: 42), String(repeating: "A", count: 44),
                                  String(repeating: "A", count: 42) + "=", ""])
  func rejects(_ raw: String) { #expect(DeviceCredential(validating: raw) == nil) }
}
