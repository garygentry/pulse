import Foundation
import Testing
@testable import PulseKit
import PulseMock
import PulseTestSupport

/// Pins `PushLimits` and the push enums to their sources in this repository: the web-data push contract constants,
/// the push wire types, and the generated limits table in `CONTRACT.md`. Rows are found by key, never by line.
@Suite("PushLimits matches the contract sources", .tags(.sourceScan, .fixtures))
struct PushLimitsSourceGuardTests {
  // MARK: Sources

  struct Sources {
    let pushTS: String
    let wireTS: String
    let webConstantsTS: String
    let contractMD: String
    let swift: String
  }

  static func sources() throws -> Sources {
    let contractDir = try FixtureCatalog.locate().resolvedRoot
    let repo = contractDir.deletingLastPathComponent()
    func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    return Sources(
      pushTS: try read(repo.appending(path: "packages/web-data/src/contract/push.ts")),
      wireTS: try read(repo.appending(path: "packages/web-data/src/wire/push.ts")),
      webConstantsTS: try read(repo.appending(path: "apps/web/src/server/push/constants.ts")),
      contractMD: try read(contractDir.appending(path: "CONTRACT.md")),
      swift: try SourceTree.read("Packages/PulseKit/Sources/PulseKit/Push/PushLimits.swift"))
  }

  // MARK: Parsers

  /// `export const NAME: RegExp = /body/flags;` → `(body, flags)`.
  static func tsPattern(_ name: String, in text: String) -> (body: String, flags: String)? {
    let prefix = "export const \(name): RegExp = /"
    for line in text.split(separator: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix(prefix), trimmed.hasSuffix(";") else { continue }
      let rest = trimmed.dropFirst(prefix.count).dropLast()
      guard let slash = rest.lastIndex(of: "/") else { return nil }
      let body = String(rest[..<slash])
      let flags = String(rest[rest.index(after: slash)...])
      guard !body.isEmpty, flags.allSatisfy({ $0.isLowercase }) else { return nil }
      return (body, flags)
    }
    return nil
  }

  /// `static var name: Regex<Substring> { #/body/# }` → `body`.
  static func swiftPattern(_ name: String, in text: String) -> String? {
    let prefix = "public static var \(name): Regex<Substring> { #/"
    let suffix = "/# }"
    for line in text.split(separator: "\n") {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      guard trimmed.hasPrefix(prefix), trimmed.hasSuffix(suffix) else { continue }
      let body = String(trimmed.dropFirst(prefix.count).dropLast(suffix.count))
      return body.isEmpty ? nil : body
    }
    return nil
  }

  /// The members of the single bracket class in `body`: `\p{X}` property names and literal characters (with `\-`
  /// unescaped). `nil` when there is no class.
  static func bracketClass(_ body: String) -> (properties: Set<String>, literals: Set<Unicode.Scalar>)? {
    guard let open = body.firstIndex(of: "["), let close = body.lastIndex(of: "]"), open < close else { return nil }
    let scalars = Array(body[body.index(after: open)..<close].unicodeScalars)
    var properties: Set<String> = [], literals: Set<Unicode.Scalar> = []
    var i = 0
    while i < scalars.count {
      if scalars[i] == "\\", i + 1 < scalars.count {
        if scalars[i + 1] == "p", i + 2 < scalars.count, scalars[i + 2] == "{" {
          var j = i + 3, name = ""
          while j < scalars.count, scalars[j] != "}" { name.unicodeScalars.append(scalars[j]); j += 1 }
          guard j < scalars.count, !name.isEmpty else { return nil }
          properties.insert(name)
          i = j + 1
        } else {
          literals.insert(scalars[i + 1])
          i += 2
        }
      } else {
        literals.insert(scalars[i])
        i += 1
      }
    }
    return (properties, literals)
  }

  /// Rows of the generated limits table: `(first cell, backticked key, leading integer of the third cell)`.
  static func limitRows(_ markdown: String) -> [(group: String, key: String, value: Int)] {
    guard let start = markdown.range(of: "<!-- generated:limits -->"),
          let end = markdown.range(of: "<!-- /generated:limits -->"), start.upperBound < end.lowerBound
    else { return [] }
    var rows: [(String, String, Int)] = []
    for line in markdown[start.upperBound..<end.lowerBound].split(separator: "\n") {
      let cells = line.split(separator: "|", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
      guard cells.count >= 5, cells[0].isEmpty else { continue }
      let label = cells[2]
      guard let close = label.lastIndex(of: "`"),
            let open = label[..<close].lastIndex(of: "`") else { continue }
      let key = String(label[label.index(after: open)..<close])
      guard let value = Int(cells[3].prefix(while: \.isNumber)) else { continue }
      rows.append((cells[1], key, value))
    }
    return rows
  }

  /// The string literals of `export type Name = "a" | "b" …;`, which may span lines.
  static func unionMembers(_ name: String, in text: String) -> [String] {
    guard let start = text.range(of: "export type \(name) ="),
          let end = text[start.upperBound...].firstIndex(of: ";") else { return [] }
    return quoted(String(text[start.upperBound..<end]))
  }

  /// The string literals of `export const PUSH_CATEGORIES … ([ … ]`, in order.
  static func categoryList(_ text: String) -> [String] {
    guard let start = text.range(of: "export const PUSH_CATEGORIES"),
          let open = text[start.upperBound...].range(of: "(["),
          let close = text[open.upperBound...].firstIndex(of: "]") else { return [] }
    return quoted(String(text[open.upperBound..<close]))
  }

  static func quoted(_ text: String) -> [String] {
    text.split(separator: "\"", omittingEmptySubsequences: false).enumerated()
      .filter { $0.offset % 2 == 1 }.map { String($0.element) }
  }

  // MARK: Tests

  @Test("Each pattern literal equals its TypeScript source", arguments: [
    ("PAIR_TOKEN_PATTERN", "pairTokenPattern"),
    ("DEVICE_CREDENTIAL_PATTERN", "deviceCredentialPattern"),
    ("DEVICE_ID_PATTERN", "deviceIDPattern"),
    ("APNS_TOKEN_PATTERN", "apnsTokenPattern"),
  ])
  func patternsEqual(_ tsName: String, _ swiftName: String) throws {
    let s = try Self.sources()
    let ts = try #require(Self.tsPattern(tsName, in: s.pushTS))
    let swift = try #require(Self.swiftPattern(swiftName, in: s.swift))
    #expect(ts.body == swift)
  }

  @Test("The fingerprint pattern is 16 lowercase hex characters, as the web constant and wire doc say")
  func fingerprint() throws {
    let s = try Self.sources()
    let swift = try #require(Self.swiftPattern("fingerprintPattern", in: s.swift))
    #expect(swift == "^[0-9a-f]{16}$")
    #expect(s.wireTS.contains("16 lowercase hex characters (`AM_FINGERPRINT_PATTERN`)"))
    let web = try #require(Self.tsPattern("AM_FINGERPRINT_PATTERN", in: s.webConstantsTS))
    #expect(web.body == swift)
    #expect(PushLimits.isFingerprint("0123456789abcdef"))
    #expect(!PushLimits.isFingerprint("0123456789ABCDEF"))
    #expect(!PushLimits.isFingerprint("0123456789abcdef\n"))
  }

  @Test("The display-name class equals DISPLAY_NAME_PATTERN's class")
  func displayNameClass() throws {
    let s = try Self.sources()
    let ts = try #require(Self.tsPattern("DISPLAY_NAME_PATTERN", in: s.pushTS))
    #expect(ts.flags.contains("u"))
    #expect(ts.body.hasPrefix("^[") && ts.body.hasSuffix("]+$"))
    let cls = try #require(Self.bracketClass(ts.body))
    #expect(cls.properties == PushLimits.displayNameClasses)
    #expect(cls.literals == PushLimits.displayNameLiterals)
  }

  @Test("Display-name behaviour on letters, numbers, literals and excluded scalars")
  func displayNameBehaviour() {
    for accepted in ["Ab9 '’.-_()#", "Ünïcødé", "名前", "٣"] {
      #expect(PushLimits.isValidDisplayName(accepted), "\(accepted)")
    }
    for rejected in ["!", "📱", "\u{0301}", "\t", "/"] {
      #expect(!PushLimits.isValidDisplayName(rejected), "\(rejected.unicodeScalars.map(\.value))")
    }
    #expect(!PushLimits.isValidDisplayName(""))
    #expect(PushLimits.isValidDisplayName(String(repeating: "é", count: 32)))
    #expect(!PushLimits.isValidDisplayName(String(repeating: "é", count: 33)))
  }

  @Test("Byte and count limits equal the CONTRACT.md limits table")
  func limits() throws {
    let rows = Self.limitRows(try Self.sources().contractMD)
    try #require(!rows.isEmpty)
    func value(_ group: String, _ key: String) throws -> Int {
      let matches = rows.filter { $0.group == group && $0.key == key }
      try #require(matches.count == 1, "\(group) / \(key)")
      return matches[0].value
    }
    #expect(try value("requests", "bodyBytes") == PushLimits.requestBodyBytes)
    let push = "push payload and registration"
    #expect(try value(push, "payloadBytes") == PushLimits.payloadBytes)
    #expect(try value(push, "titleBytes") == PushLimits.titleBytes)
    #expect(try value(push, "bodyBytes") == PushLimits.bodyBytes)
    #expect(try value(push, "displayNameBytes") == PushLimits.displayNameBytes)
    #expect(try value(push, "apnsTokenMaxChars") == PushLimits.apnsTokenMaxChars)
    #expect(try value("alerts", "alerts") == PushLimits.badgeAlertCap)
  }

  @Test("BEARER_CREDENTIAL_PATTERN is `Bearer ` plus the credential pattern")
  func bearer() throws {
    let s = try Self.sources()
    let bearer = try #require(Self.tsPattern("BEARER_CREDENTIAL_PATTERN", in: s.pushTS))
    let credential = try #require(Self.swiftPattern("deviceCredentialPattern", in: s.swift))
    #expect(bearer.body == "^Bearer " + credential.dropFirst())
  }

  @Test("Each push enum's raw values equal its wire union")
  func enumUnions() throws {
    let wire = try Self.sources().wireTS
    let expected: [(String, Set<String>)] = [
      ("PushEnvironment", Set(PushEnvironment.allCases.map(\.rawValue))),
      ("PushSeverity", Set(PushSeverity.allCases.map(\.rawValue))),
      ("PushAlertStatus", Set(PushAlertStatus.allCases.map(\.rawValue))),
      ("PushKind", Set(PushKind.allCases.map(\.rawValue))),
      ("PushInterruptionLevel", Set(PushInterruptionLevel.allCases.map(\.rawValue))),
      ("PushCategory", Set(PushCategory.allCases.map(\.rawValue))),
      ("PushTargetScreen", Set(PushTargetScreen.allCases.map(\.rawValue))),
    ]
    for (name, swift) in expected {
      if name == "PushTargetScreen" {
        // A discriminated union of objects in the wire file: compare its `screen` literals instead.
        let screens = Self.targetScreens(wire)
        try #require(!screens.isEmpty)
        #expect(screens == swift, "\(name)")
        continue
      }
      let members = Self.unionMembers(name, in: wire)
      try #require(!members.isEmpty, "\(name)")
      #expect(Set(members) == swift, "\(name)")
    }
  }

  /// The `screen: "x"` literals inside `export type PushTarget = …;`.
  static func targetScreens(_ text: String) -> Set<String> {
    guard let start = text.range(of: "export type PushTarget ="),
          let end = text[start.upperBound...].range(of: "};") ?? text[start.upperBound...].range(of: ";")
    else { return [] }
    var result: Set<String> = []
    for line in text[start.upperBound..<end.upperBound].split(separator: "\n") where line.contains("screen:") {
      if let literal = quoted(String(line)).first { result.insert(literal) }
    }
    return result
  }

  @Test("PUSH_CATEGORIES order equals PushCategory.allCases")
  func categoriesOrder() throws {
    let list = Self.categoryList(try Self.sources().pushTS)
    try #require(!list.isEmpty)
    #expect(list == PushCategory.allCases.map(\.rawValue))
  }

  @Test("Every parser returns nothing on malformed input")
  func parsersCanFail() {
    #expect(Self.tsPattern("PAIR_TOKEN_PATTERN", in: "export const PAIR_TOKEN_PATTERN = \"x\";") == nil)
    #expect(Self.tsPattern("PAIR_TOKEN_PATTERN", in: "export const PAIR_TOKEN_PATTERN: RegExp = //;") == nil)
    #expect(Self.swiftPattern("pairTokenPattern", in: "static let pairTokenPattern = 1") == nil)
    #expect(Self.bracketClass("^abc$") == nil)
    #expect(Self.bracketClass("[\\p{]") == nil)
    #expect(Self.limitRows("| requests | x (`bodyBytes`) | 4096 | bytes | y |").isEmpty)
    #expect(Self.limitRows("<!-- generated:limits -->\n| a | no key | 1 | b | c |\n<!-- /generated:limits -->")
              .isEmpty)
    #expect(Self.unionMembers("PushKind", in: "export interface PushKind { }").isEmpty)
    #expect(Self.categoryList("export const OTHER = Object.freeze([\"A\"]);").isEmpty)
    #expect(Self.categoryList("export const PUSH_CATEGORIES: readonly string[] = [];").isEmpty)
    #expect(Self.targetScreens("export type Other = { screen: \"x\" };").isEmpty)
  }
}
