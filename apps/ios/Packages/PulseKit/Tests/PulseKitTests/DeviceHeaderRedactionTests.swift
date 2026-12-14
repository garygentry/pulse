import Foundation
import Testing
@testable import PulseKit

@Suite("DeviceHeaderAuthorization and endpoints carrying it are redacted")
struct DeviceHeaderRedactionTests {
  static let key = IdempotencyKey(validating: String(repeating: "0", count: 32))!

  static var endpoints: [Endpoint] {
    [Endpoint.mutation(.acknowledge, body: Data("{}".utf8), key: key, credential: TestCredential.a,
                       timeout: .seconds(5)),
     Endpoint.mutation(.expireSilence, body: Data("{}".utf8), key: key, credential: TestCredential.a,
                       timeout: .seconds(5)),
     Endpoint.session(announcing: .current, credential: TestCredential.a)]
  }

  @Test("Every textual form of the header wrapper is redacted")
  func wrapper() {
    let raw = TestCredential.a.revealForAuthorization()
    let header = DeviceHeaderAuthorization(TestCredential.a)
    #expect(String(describing: header) == "X-Pulse-Device <redacted>")
    #expect(header.debugDescription == "X-Pulse-Device <redacted>")
    #expect(String(reflecting: header) == "X-Pulse-Device <redacted>")
    #expect(Mirror(reflecting: header).children.isEmpty)
    var dumped = ""
    dump(header, to: &dumped)
    #expect(!dumped.contains(raw))
    #expect(!String(describing: [header]).contains(raw))
    #expect(!String(describing: Optional(header)).contains(raw))
    #expect(header.headerValue == raw)
  }

  @Test("String(describing:), debugDescription, dump and Mirror of an endpoint never contain the credential")
  func endpoint() throws {
    let raw = TestCredential.a.revealForAuthorization()
    for e in Self.endpoints {
      #expect(e.deviceHeader != nil)
      var dumped = ""
      dump(e, to: &dumped)
      let mirrored = Mirror(reflecting: e).children.map { "\($0.label ?? ""): \($0.value)" }.joined(separator: "\n")
      for text in [String(describing: e), String(reflecting: e), dumped, mirrored,
                   String(describing: [e]), String(describing: Optional(e))] {
        #expect(!text.contains(raw), "\(e.operation)")
      }
      #expect(String(describing: e).contains("X-Pulse-Device <redacted>"))
      #expect(!e.headers.values.contains(raw))
      let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
      #expect(!String(describing: r).contains(raw))
      #expect(!String(reflecting: r).contains(raw))
    }
  }
}
