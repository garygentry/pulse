import Foundation
import PulseKit
import Testing
@testable import NotificationsCore

/// One display-name table row: an input, its sanitised default and its validation result.
struct DisplayNameRow: Sendable, CustomTestStringConvertible {
  let label: String
  let input: String
  let sanitised: String
  let problem: DisplayNameProblem?

  var testDescription: String { label }
}

enum DisplayNameRows {
  static let a64 = String(repeating: "A", count: 64)
  static let a65 = String(repeating: "A", count: 65)
  static let e32 = String(repeating: "\u{E9}", count: 32)
  static let e33 = String(repeating: "\u{E9}", count: 33)
  static let a63 = String(repeating: "A", count: 63)

  nonisolated static let rows: [DisplayNameRow] = [
    DisplayNameRow(label: "iPhone", input: "iPhone", sanitised: "iPhone", problem: nil),
    DisplayNameRow(label: "padded iPad", input: "  iPad  ", sanitised: "iPad", problem: nil),
    DisplayNameRow(label: "right single quote", input: "Ops\u{2019} iPhone", sanitised: "Ops\u{2019} iPhone",
                   problem: nil),
    DisplayNameRow(label: "every literal", input: "Ops' iPhone (2) #1", sanitised: "Ops' iPhone (2) #1", problem: nil),
    DisplayNameRow(label: "trailing emoji", input: "Phone \u{1F4F1}", sanitised: "Phone",
                   problem: .invalidCharacters),
    DisplayNameRow(label: "emoji only", input: "\u{1F4F1}", sanitised: DisplayName.fallback,
                   problem: .invalidCharacters),
    DisplayNameRow(label: "empty", input: "", sanitised: DisplayName.fallback, problem: .empty),
    DisplayNameRow(label: "spaces", input: "   ", sanitised: DisplayName.fallback, problem: .empty),
    DisplayNameRow(label: "decomposed diaeresis", input: "Zoe\u{0308}", sanitised: "Zo\u{EB}",
                   problem: .invalidCharacters),
    DisplayNameRow(label: "precomposed diaeresis", input: "Zo\u{EB}", sanitised: "Zo\u{EB}", problem: nil),
    DisplayNameRow(label: "uncomposable mark", input: "a\u{20DD}", sanitised: "a", problem: .invalidCharacters),
    DisplayNameRow(label: "64 A", input: a64, sanitised: a64, problem: nil),
    DisplayNameRow(label: "65 A", input: a65, sanitised: a64, problem: .tooLong),
    DisplayNameRow(label: "32 e-acute (64 bytes)", input: e32, sanitised: e32, problem: nil),
    DisplayNameRow(label: "33 e-acute (66 bytes)", input: e33, sanitised: e32, problem: .tooLong),
    DisplayNameRow(label: "embedded newline", input: "ab\ncd", sanitised: "abcd", problem: .invalidCharacters),
    DisplayNameRow(label: "slash", input: "ab/cd", sanitised: "abcd", problem: .invalidCharacters),
    DisplayNameRow(label: "angle brackets", input: "ab<cd>", sanitised: "abcd", problem: .invalidCharacters),
    DisplayNameRow(label: "cut exposes a space", input: a63 + " \u{E9}", sanitised: a63, problem: .tooLong),
  ]

  /// Every table input plus extra edge cases, for the round-trip and agreement properties.
  nonisolated static let corpus: [String] = rows.map(\.input) + [
    "\t iPhone \n", "iPhone 17 Pro \u{1F680}", "Example\u{2019}s (2) #1", "!", "e\u{0301}", "\u{0301}",
    String(repeating: "\u{1F4F1}", count: 40), String(repeating: "\u{4E2D}", count: 22),
    String(repeating: "\u{4E2D}", count: 21) + "a", "Caf\u{E9} \u{2163}", "a\u{200D}b", "\u{00A0}x\u{00A0}",
    "x\u{0000}y", "_-.()#", "\u{0661}\u{0662}",
  ]
}

@Suite("DisplayName sanitise and validate")
struct DisplayNameTests {
  @Test("sanitise matches the table", arguments: DisplayNameRows.rows)
  func sanitise(_ row: DisplayNameRow) {
    #expect(DisplayName.sanitise(deviceModel: row.input) == row.sanitised)
  }

  @Test("validate matches the table", arguments: DisplayNameRows.rows)
  func validate(_ row: DisplayNameRow) {
    #expect(DisplayName.validate(row.input) == row.problem)
  }

  @Test("A sanitised name always validates", arguments: DisplayNameRows.corpus)
  func sanitisedAlwaysValid(_ input: String) {
    let name = DisplayName.sanitise(deviceModel: input)
    #expect(DisplayName.validate(name) == nil, "sanitised \(input.debugDescription) → \(name.debugDescription)")
  }

  @Test("The table is non-empty and covers every outcome")
  func tableCoverage() {
    #expect(DisplayNameRows.rows.count == 19)
    let problems = Set(DisplayNameRows.rows.map { $0.problem.map { "\($0)" } ?? "nil" })
    #expect(problems == ["nil", "empty", "tooLong", "invalidCharacters"])
  }

  @Test("The fallback is iPhone and itself valid")
  func fallback() {
    #expect(DisplayName.fallback == "iPhone")
    #expect(DisplayName.validate(DisplayName.fallback) == nil)
  }
}

@Suite("DisplayName agrees with PairingRedeemRequest")
struct DisplayNameAgreementTests {
  static let token = "AAAAAAAAAAAAAAAAAAAAAA"

  /// `true` when the request rejects the name (as opposed to accepting it or failing for another reason).
  static func requestRejectsName(_ name: String) -> Bool {
    do {
      _ = try PairingRedeemRequest(validatingToken: token, displayName: name)
      return false
    } catch {
      return error == .displayName
    }
  }

  @Test("validate(n) == nil exactly when the request accepts the name",
        arguments: DisplayNameRows.corpus + DisplayNameRows.corpus.map { DisplayName.sanitise(deviceModel: $0) })
  func agrees(_ name: String) {
    #expect((DisplayName.validate(name) == nil) == !Self.requestRejectsName(name), "\(name.debugDescription)")
  }

  @Test("The token used is a valid pairing token")
  func tokenIsValid() {
    #expect(PushLimits.isPairToken(Self.token))
    #expect(Self.requestRejectsName("") == true)
    #expect(Self.requestRejectsName("iPhone") == false)
  }
}

@Suite("UTF8Text truncation")
struct UTF8TextTests {
  @Test("ASCII is cut at the byte bound")
  func ascii() {
    #expect(UTF8Text.truncated("abcdef", maxBytes: 3) == "abc")
    #expect(UTF8Text.truncated("abc", maxBytes: 3) == "abc")
    #expect(UTF8Text.truncated("abc", maxBytes: 10) == "abc")
  }

  @Test("A 2-byte scalar is never split")
  func twoByte() {
    #expect(UTF8Text.truncated("\u{E9}\u{E9}", maxBytes: 3) == "\u{E9}")
    #expect(UTF8Text.truncated("\u{E9}\u{E9}", maxBytes: 4) == "\u{E9}\u{E9}")
    #expect(UTF8Text.truncated("a\u{E9}", maxBytes: 2) == "a")
  }

  @Test("A 4-byte scalar is never split")
  func fourByte() {
    #expect(UTF8Text.truncated("a\u{1F600}", maxBytes: 4) == "a")
    #expect(UTF8Text.truncated("a\u{1F600}", maxBytes: 5) == "a\u{1F600}")
    #expect(UTF8Text.truncated("\u{1F600}", maxBytes: 3) == "")
  }

  @Test("A combining mark may be cut from its base (scalar, not grapheme, boundary)")
  func scalarBoundary() {
    #expect(UTF8Text.truncated("e\u{0301}", maxBytes: 1) == "e")
  }

  @Test("maxBytes of zero or less gives the empty string")
  func nonPositive() {
    #expect(UTF8Text.truncated("abc", maxBytes: 0) == "")
    #expect(UTF8Text.truncated("abc", maxBytes: -1) == "")
    #expect(UTF8Text.truncated("", maxBytes: 0) == "")
  }

  @Test("The result never exceeds the bound", arguments: DisplayNameRows.corpus)
  func bounded(_ s: String) {
    for bound in 0...70 { #expect(UTF8Text.truncated(s, maxBytes: bound).utf8.count <= bound) }
  }
}
