import Foundation
import Testing
@testable import PulseKit
import PulseMock
import PulseTestSupport

/// Pins `MutationLimits` to `CONTRACT_LIMITS.mutation` in the web-data limits module and to the generated limits
/// table in `CONTRACT.md`. Every expected value is read from those files; rows and keys are found by key, never by
/// line. This suite also covers the mutation-limits fixture check (Swift mutation bounds equal `limits.ts`).
@Suite("MutationLimits matches the contract sources", .tags(.sourceScan, .fixtures))
struct MutationLimitsSourceGuardTests {
  // MARK: Sources

  struct Sources {
    let limitsTS: String
    let contractMD: String
    let swift: String
  }

  static func sources(swift path: String = "Packages/PulseKit/Sources/PulseKit/Mutations/MutationLimits.swift")
    throws -> Sources
  {
    let contractDir = try FixtureCatalog.locate().resolvedRoot
    let repo = contractDir.deletingLastPathComponent()
    func read(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
    return Sources(
      limitsTS: try read(repo.appending(path: "packages/web-data/src/contract/limits.ts")),
      contractMD: try read(contractDir.appending(path: "CONTRACT.md")),
      swift: try SourceTree.read(path))
  }

  // MARK: Parsers

  /// A `CONTRACT_LIMITS` value: an integer or a string literal.
  enum TSValue: Equatable {
    case int(Int)
    case string(String)

    var int: Int? { if case .int(let v) = self { v } else { nil } }
    var string: String? { if case .string(let v) = self { v } else { nil } }
  }

  /// The `key: value` entries of `group: Object.freeze({ … })` in `limits.ts`, each line optionally led by a
  /// `/** … */` doc comment. Integers may use `_` separators. Empty when the group is absent or malformed.
  static func tsGroup(_ group: String, in text: String) -> [String: TSValue] {
    guard let start = text.range(of: "\(group): Object.freeze({"),
          let end = text[start.upperBound...].range(of: "} as const)") else { return [:] }
    var result: [String: TSValue] = [:]
    for rawLine in text[start.upperBound..<end.lowerBound].split(separator: "\n") {
      var line = Substring(rawLine.trimmingCharacters(in: .whitespaces))
      if line.hasPrefix("/**") {
        guard let close = line.range(of: "*/") else { continue }
        line = line[close.upperBound...]
      }
      line = Substring(line.trimmingCharacters(in: .whitespaces))
      guard line.hasSuffix(","), let colon = line.firstIndex(of: ":") else { continue }
      let key = String(line[..<colon])
      guard !key.isEmpty, key.allSatisfy({ $0.isLetter || $0.isNumber }) else { continue }
      let raw = line[line.index(after: colon)...].dropLast().trimmingCharacters(in: .whitespaces)
      if raw.count >= 2, raw.hasPrefix("\""), raw.hasSuffix("\"") {
        result[key] = .string(String(raw.dropFirst().dropLast()))
      } else if let n = Int(raw.replacingOccurrences(of: "_", with: "")) {
        result[key] = .int(n)
      }
    }
    return result
  }

  /// Rows of the generated limits table: `(first cell, backticked key, maximum cell)`. The maximum is the text of a
  /// code cell (`` `x` ``) or else the leading integer.
  static func tableRows(_ markdown: String) -> [(group: String, key: String, value: TSValue)] {
    guard let start = markdown.range(of: "<!-- generated:limits -->"),
          let end = markdown.range(of: "<!-- /generated:limits -->"), start.upperBound < end.lowerBound
    else { return [] }
    var rows: [(String, String, TSValue)] = []
    for line in markdown[start.upperBound..<end.lowerBound].split(separator: "\n") {
      let cells = line.split(separator: "|", omittingEmptySubsequences: false)
        .map { $0.trimmingCharacters(in: .whitespaces) }
      guard cells.count >= 5, cells[0].isEmpty else { continue }
      let label = cells[2]
      guard let close = label.lastIndex(of: "`"),
            let open = label[..<close].lastIndex(of: "`") else { continue }
      let key = String(label[label.index(after: open)..<close])
      let cell = cells[3]
      if cell.count >= 2, cell.hasPrefix("`"), cell.hasSuffix("`") {
        rows.append((cells[1], key, .string(String(cell.dropFirst().dropLast()))))
      } else if let n = Int(cell.prefix(while: \.isNumber)) {
        rows.append((cells[1], key, .int(n)))
      }
    }
    return rows
  }

  /// The one row for `group` / `key`; fails the test unless exactly one exists.
  static func row(_ group: String, _ key: String, in rows: [(group: String, key: String, value: TSValue)])
    throws -> TSValue
  {
    let matches = rows.filter { $0.group == group && $0.key == key }
    try #require(matches.count == 1, "\(group) / \(key)")
    return matches[0].value
  }

  // MARK: Tests

  /// Integer constants and the `CONTRACT_LIMITS.mutation` key each mirrors.
  static let intKeys: [(String, Int)] = [
    ("bodyBytes", MutationLimits.bodyBytes),
    ("noteMaxChars", MutationLimits.noteMaxChars),
    ("rationaleMinChars", MutationLimits.rationaleMinChars),
    ("rationaleMaxChars", MutationLimits.rationaleMaxChars),
    ("silenceCommentMaxBytes", MutationLimits.silenceCommentMaxBytes),
    ("matchersMin", MutationLimits.matchersMin),
    ("matchersMax", MutationLimits.matchersMax),
    ("matcherNameMaxBytes", MutationLimits.matcherNameMaxBytes),
    ("matcherValueMaxBytes", MutationLimits.matcherValueMaxBytes),
    ("idMaxBytes", MutationLimits.idMaxBytes),
  ]

  /// String constants and the key each mirrors.
  static let stringKeys: [(String, String)] = [
    ("silenceCommentPrefix", MutationLimits.silenceCommentPrefix),
    ("labelNamePattern", MutationLimits.labelNamePattern),
    ("idempotencyKeyPattern", MutationLimits.idempotencyKeyPattern),
  ]

  /// Keys with no Swift constant: the free-text control rule is enforced by the app-side validator.
  static let unmirroredKeys: Set<String> = ["textControlRule"]

  @Test("Every CONTRACT_LIMITS.mutation key is mirrored or deliberately unmirrored")
  func coverage() throws {
    let ts = Self.tsGroup("mutation", in: try Self.sources().limitsTS)
    try #require(!ts.isEmpty)
    let covered = Set(Self.intKeys.map(\.0)).union(Self.stringKeys.map(\.0)).union(Self.unmirroredKeys)
      .union(["silenceMaxDurationMs"])
    #expect(Set(ts.keys) == covered)
  }

  @Test("Integer constants equal limits.ts and the CONTRACT.md table")
  func integers() throws {
    let s = try Self.sources()
    let ts = Self.tsGroup("mutation", in: s.limitsTS)
    let rows = Self.tableRows(s.contractMD)
    for (key, swift) in Self.intKeys {
      let tsValue = try #require(ts[key]?.int, "\(key)")
      #expect(swift == tsValue, "\(key)")
      #expect(try Self.row("phone mutations", key, in: rows) == .int(swift), "\(key)")
    }
  }

  @Test("String constants equal limits.ts and the CONTRACT.md table")
  func strings() throws {
    let s = try Self.sources()
    let ts = Self.tsGroup("mutation", in: s.limitsTS)
    let rows = Self.tableRows(s.contractMD)
    for (key, swift) in Self.stringKeys {
      let tsValue = try #require(ts[key]?.string, "\(key)")
      #expect(swift == tsValue, "\(key)")
      #expect(try Self.row("phone mutations", key, in: rows) == .string(swift), "\(key)")
    }
  }

  @Test("silenceMaxDuration equals silenceMaxDurationMs")
  func duration() throws {
    let s = try Self.sources()
    let ms = try #require(Self.tsGroup("mutation", in: s.limitsTS)["silenceMaxDurationMs"]?.int)
    #expect(MutationLimits.silenceMaxDuration == .milliseconds(ms))
    #expect(try Self.row("phone mutations", "silenceMaxDurationMs", in: Self.tableRows(s.contractMD)) == .int(ms))
  }

  @Test("Each regex literal equals its TypeScript pattern string", arguments: [
    ("idempotencyKeyPattern", "idempotencyKeyRegex"),
    ("labelNamePattern", "labelNameRegex"),
  ])
  func regexes(_ tsKey: String, _ swiftName: String) throws {
    let s = try Self.sources()
    let ts = try #require(Self.tsGroup("mutation", in: s.limitsTS)[tsKey]?.string)
    let swift = try #require(PushLimitsSourceGuardTests.swiftPattern(swiftName, in: s.swift))
    #expect(swift == ts)
  }

  @Test("The request-timeout floor is 100 ms")
  func timeoutFloor() {
    #expect(MutationLimits.minimumRequestTimeout == .milliseconds(100))
  }

  @Test("Predicates accept and reject at the grammar's edges")
  func predicates() {
    #expect(MutationLimits.isIdempotencyKey(String(repeating: "a", count: 8)))
    #expect(MutationLimits.isIdempotencyKey(String(repeating: "Z", count: 128)))
    #expect(!MutationLimits.isIdempotencyKey(String(repeating: "a", count: 7)))
    #expect(!MutationLimits.isIdempotencyKey(String(repeating: "a", count: 129)))
    #expect(!MutationLimits.isIdempotencyKey("abcdefgh\n"))
    #expect(MutationLimits.isLabelName("_alert_name9"))
    #expect(!MutationLimits.isLabelName("9alert"))
    #expect(!MutationLimits.isLabelName(""))
    #expect(!MutationLimits.isLabelName("alert-name"))
  }

  @Test("isWireID bounds bytes and rejects control scalars")
  func wireID() {
    #expect(!MutationLimits.isWireID(""))
    #expect(MutationLimits.isWireID(String(repeating: "a", count: 128)))
    #expect(!MutationLimits.isWireID(String(repeating: "a", count: 129)))
    #expect(!MutationLimits.isWireID(String(repeating: "é", count: 65)))  // 130 bytes
    #expect(!MutationLimits.isWireID("abc\u{0007}def"))
    #expect(!MutationLimits.isWireID("abc\ndef"))
    #expect(MutationLimits.isWireID("0123456789abcdef"))
  }

  @Test("Every parser returns nothing on malformed input")
  func parsersCanFail() {
    #expect(Self.tsGroup("mutation", in: "const x = { mutation: { a: 1 } };").isEmpty)
    #expect(Self.tsGroup("mutation", in: "mutation: Object.freeze({\n  a: b,\n} as const)").isEmpty)
    #expect(Self.tsGroup("mutation", in: "mutation: Object.freeze({\n  /** x */ a: 1,\n} as const)") == ["a": .int(1)])
    #expect(Self.tableRows("| phone mutations | x (`a`) | 1 | b | c |").isEmpty)
    #expect(Self.tableRows("<!-- generated:limits -->\n| a | no key | 1 | b | c |\n<!-- /generated:limits -->")
              .isEmpty)
    #expect(Self.tableRows("<!-- generated:limits -->\n| a | k (`k`) | n/a | b | c |\n<!-- /generated:limits -->")
              .isEmpty)
  }
}
