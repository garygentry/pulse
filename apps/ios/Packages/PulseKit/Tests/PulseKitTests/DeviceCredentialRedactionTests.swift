import Foundation
import Testing
@testable import PulseKit

@Suite("DeviceCredential and BearerAuthorization are redacted")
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

  @Test("PairingRedemption and Endpoint never print the credential")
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

    for endpoint in [Endpoint.deviceRegister(body: Data("{}".utf8), credential: redemption.credential),
                     Endpoint.deviceRemove(credential: redemption.credential)] {
      var endpointDump = ""
      dump(endpoint, to: &endpointDump)
      for text in [String(describing: endpoint), String(reflecting: endpoint), endpointDump] {
        #expect(!text.contains(raw))
      }
      let authorization = try #require(endpoint.authorization)
      #expect(String(describing: authorization) == "Bearer <redacted>")
      #expect(String(reflecting: authorization) == "Bearer <redacted>")
      #expect(Mirror(reflecting: authorization).children.isEmpty)
      #expect(authorization.headerValue == "Bearer " + raw)
    }
  }

  @Test("Validation", arguments: [String(repeating: "A", count: 42), String(repeating: "A", count: 44),
                                  String(repeating: "A", count: 42) + "=", ""])
  func rejects(_ raw: String) { #expect(DeviceCredential(validating: raw) == nil) }
}
