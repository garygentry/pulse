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

  /// Compile-time half of the check: `NonConformance` (below) makes each call ambiguous, so this file stops
  /// compiling if `SecretParameter` ever gains one of these conformances.
  @Test func nonConformanceIsCheckedAtCompileTime() {
    NonConformance.notEncodable(SecretParameter.self)
    NonConformance.notDecodable(SecretParameter.self)
    NonConformance.notEquatable(SecretParameter.self)
    NonConformance.notHashable(SecretParameter.self)
  }
}

/// A static assertion helper. Each name has two overloads, one constrained to `Probe` and one to the protocol the
/// type must NOT adopt. Neither constraint is more specific than the other, so for a type that conforms to both the
/// call is ambiguous and the build fails ("ambiguous use of 'notEncodable'"). For a `Probe`-only type the call
/// resolves to the `Probe` overload and does nothing.
enum NonConformance {
  protocol Probe {}
  static func notEncodable<T: Probe>(_: T.Type) {}
  static func notEncodable<T: Encodable>(_: T.Type) {}
  static func notDecodable<T: Probe>(_: T.Type) {}
  static func notDecodable<T: Decodable>(_: T.Type) {}
  static func notEquatable<T: Probe>(_: T.Type) {}
  static func notEquatable<T: Equatable>(_: T.Type) {}
  static func notHashable<T: Probe>(_: T.Type) {}
  static func notHashable<T: Hashable>(_: T.Type) {}
}

extension SecretParameter: NonConformance.Probe {}
