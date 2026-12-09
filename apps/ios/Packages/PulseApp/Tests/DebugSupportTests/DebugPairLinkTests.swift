import Foundation
import Testing
@testable import DebugSupport

@Suite struct DebugPairLinkTests {
  private func url(_ s: String) -> URL { URL(string: s)! }
  static let token = String(repeating: "A", count: 22)

  @Test("A well-formed pair link yields its index and token, in either item order")
  func valid() {
    let expected = DebugPairLink.Request(serverIndex: 1, token: Self.token)
    #expect(DebugPairLink.request(in: url("pulse://debug/pair?server=1&pair=\(Self.token)")) == expected)
    #expect(DebugPairLink.request(in: url("pulse://debug/pair?pair=\(Self.token)&server=1")) == expected)
    #expect(DebugPairLink.request(in: url("PULSE://debug/pair?server=0&pair=a-b_C9"))?.serverIndex == 0)
  }

  @Test("Every other shape is nil", arguments: [
    "pulse://debug/pair",
    "pulse://debug/pair?server=0",
    "pulse://debug/pair?pair=AAAA",
    "pulse://debug/pair?server=&pair=AAAA",
    "pulse://debug/pair?server=-1&pair=AAAA",
    "pulse://debug/pair?server=100&pair=AAAA",
    "pulse://debug/pair?server=x&pair=AAAA",
    "pulse://debug/pair?server=0&pair=",
    "pulse://debug/pair?server=0&pair=AA%20AA",
    "pulse://debug/pair?server=0&pair=AAAA&extra=1",
    "pulse://debug/pair?server=0&server=1&pair=AAAA",
    "pulse://debug/pair/x?server=0&pair=AAAA",
    "pulse://debug/notify?server=0&pair=AAAA",
    "pulse://open/pair?server=0&pair=AAAA",
    "https://debug/pair?server=0&pair=AAAA",
  ])
  func invalid(raw: String) {
    #expect(DebugPairLink.request(in: url(raw)) == nil)
  }

  @Test("isPairLink is true only for pulse://debug/pair, valid or not")
  func isPairLink() {
    #expect(DebugPairLink.isPairLink(url("pulse://debug/pair")))
    #expect(DebugPairLink.isPairLink(url("pulse://debug/pair?server=x")))
    #expect(!DebugPairLink.isPairLink(url("pulse://debug/notify?scenario=resolved")))
    #expect(!DebugPairLink.isPairLink(url("pulse://open/pair")))
  }

  @Test("A request never prints its token")
  func redacted() throws {
    let request = try #require(DebugPairLink.request(in: url("pulse://debug/pair?server=0&pair=\(Self.token)")))
    #expect(!String(describing: request).contains(Self.token))
    #expect(!String(reflecting: request).contains(Self.token))
  }
}
