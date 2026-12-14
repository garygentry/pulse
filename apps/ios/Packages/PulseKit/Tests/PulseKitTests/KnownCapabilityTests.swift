import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// Pins `KnownCapability` to `KNOWN_SERVER_CAPABILITIES` and `DeviceWriteDenialCode` to `DEVICE_WRITE_DENIALS`,
/// read from the web-data sources. Lists are found by name, never by line.
@Suite("KnownCapability and DeviceWriteDenialCode match the contract sources", .tags(.sourceScan, .fixtures))
struct KnownCapabilityTests {
  static func read(_ path: String) throws -> String {
    let repo = try FixtureCatalog.locate().resolvedRoot.deletingLastPathComponent()
    return try String(contentsOf: repo.appending(path: path), encoding: .utf8)
  }

  /// The elements of `export const NAME … Object.freeze([ … ])`, in order: string literals as written, and bare
  /// identifiers resolved through `export const IDENT = "x"` in the same file. Empty when absent or unresolvable.
  static func frozenList(_ name: String, in text: String) -> [String] {
    guard let start = text.range(of: "export const \(name)"),
          let open = text[start.upperBound...].range(of: "(["),
          let close = text[open.upperBound...].firstIndex(of: "]") else { return [] }
    var result: [String] = []
    for item in text[open.upperBound..<close].split(separator: ",") {
      let token = item.trimmingCharacters(in: .whitespacesAndNewlines)
      if token.isEmpty { continue }
      if token.count >= 2, token.hasPrefix("\""), token.hasSuffix("\"") {
        result.append(String(token.dropFirst().dropLast()))
      } else if let value = constant(token, in: text) {
        result.append(value)
      } else {
        return []
      }
    }
    return result
  }

  /// `export const IDENT = "x"` → `x`.
  static func constant(_ ident: String, in text: String) -> String? {
    guard let start = text.range(of: "export const \(ident) = \"") else { return nil }
    let rest = text[start.upperBound...]
    guard let end = rest.firstIndex(of: "\"") else { return nil }
    return String(rest[..<end])
  }

  @Test("[push, writes, live-activity] equals KNOWN_SERVER_CAPABILITIES")
  func capabilities() throws {
    let list = Self.frozenList(
      "KNOWN_SERVER_CAPABILITIES", in: try Self.read("packages/web-data/src/contract/capabilities.ts"))
    try #require(!list.isEmpty)
    #expect([KnownCapability.push, KnownCapability.writes, KnownCapability.liveActivity] == list)
  }

  @Test("DeviceWriteDenialCode raw values equal DEVICE_WRITE_DENIALS in order")
  func denials() throws {
    let list = Self.frozenList("DEVICE_WRITE_DENIALS", in: try Self.read("packages/web-data/src/wire/session.ts"))
    try #require(!list.isEmpty)
    #expect(DeviceWriteDenialCode.allCases.map(\.rawValue) == list)
  }

  @Test("The list parser fails closed")
  func parserCanFail() {
    #expect(Self.frozenList("X", in: "export const Y = Object.freeze([\"a\"]);").isEmpty)
    #expect(Self.frozenList("X", in: "export const X = Object.freeze([\"a\", UNKNOWN]);").isEmpty)
    #expect(Self.frozenList("X", in: "export const A = \"b\";\nexport const X = Object.freeze([\"a\", A]);") == ["a", "b"])
  }
}
