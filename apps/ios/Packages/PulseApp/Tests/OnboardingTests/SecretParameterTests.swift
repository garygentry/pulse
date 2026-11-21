import Foundation
import PulseTestSupport
import Testing
@testable import Onboarding

@Suite("SecretParameter never prints its value")
struct SecretParameterTests {
  static let value = "Zq7Xk2Pw9Lm4Rt8Vb3Nc6Q"            // placeholder shaped like a 22-char token
  struct Holder { let secret: SecretParameter }

  @Test func noRenderingContainsAnyPartOfTheValue() {
    let s = SecretParameter(Self.value)
    var dumped = "", dumpedHolder = "", printed = ""
    dump(s, to: &dumped)
    dump(Holder(secret: s), to: &dumpedHolder)
    print(s, to: &printed); debugPrint(s, to: &printed)
    let renderings = ["\(s)", String(describing: s), String(reflecting: s), s.description, s.debugDescription,
                      dumped, dumpedHolder, printed, "\([s])", "\(Optional(s) as Any)",
                      String(describing: Holder(secret: s)), String(reflecting: Holder(secret: s))]
    let grams = (0...(Self.value.count - 4)).map { i in String(Self.value.dropFirst(i).prefix(4)) }
    for r in renderings { for g in grams { #expect(!r.contains(g), "rendering leaks '\(g)': \(r)") } }
    #expect(String(describing: s) == "<redacted>")
    #expect(s.debugDescription == "<redacted>")
    #expect(Mirror(reflecting: s).children.isEmpty)
    #expect(s.revealForRedemption() == Self.value)          // the one sanctioned read
  }

  @Test func isNotCodableOrComparable() {
    let s: Any = SecretParameter(Self.value)
    #expect(!(s is any Encodable))
    #expect(!(s is any Decodable))
    #expect(!(s is any Equatable))
    #expect(!(s is any Hashable))
    #expect(!(s is any CustomPlaygroundDisplayConvertible))
  }
}
