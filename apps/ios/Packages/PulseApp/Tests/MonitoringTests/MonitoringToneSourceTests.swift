import Foundation
import PulseTestSupport
import Testing

/// Status colour in Monitoring comes only from `StatusTables`: no `Tone.` member or `.tone =` assignment outside a
/// `StatusTables.` expression. `Tone.supportingText` (secondary text, not a status) and the chart palette file are
/// the only exceptions.
@Suite("Monitoring takes tones only from StatusTables")
struct MonitoringToneSourceTests {
  static let sources = "Packages/PulseApp/Sources/Monitoring"
  /// The one file allowed to build colours from tones directly (the chart series palette).
  static let exemptFile = "Charts/ChartPalette.swift"
  static let allowedMembers: Set<String> = ["supportingText"]

  /// `true` when `line` uses a tone outside a `StatusTables.` expression.
  static func violates(_ line: Substring) throws -> Bool {
    let code = line.split(separator: "//", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
    if code.contains("StatusTables.") { return false }
    if try Regex(#"\.tone\s*="#).firstMatch(in: code) != nil { return true }
    let member = try Regex(#"\bTone\.([A-Za-z_][A-Za-z0-9_]*)"#)
    return code.matches(of: member).contains { match in
      let name = match.output[1].substring.map(String.init) ?? ""
      return !allowedMembers.contains(name)
    }
  }

  @Test func noToneOutsideStatusTables() throws {
    var scanned = 0
    var found: [String] = []
    for file in try SourceTree.swiftFiles(under: Self.sources) where !file.path.hasSuffix(Self.exemptFile) {
      scanned += 1
      for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
      where try Self.violates(line) {
        found.append("\(file.path):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
      }
    }
    #expect(scanned > 0, "no Monitoring sources scanned: the path moved")
    #expect(found.isEmpty, "take status colour from StatusTables:\n\(found.joined(separator: "\n"))")
  }

  @Test(arguments: [
    "Text(x).foregroundStyle(Tone.ok.foreground)", "let t = Tone.ok", "presentation.tone = .warn",
    "Rectangle().fill(Tone.danger.background)",
  ])
  func flags(_ sample: String) throws {
    #expect(try Self.violates(Substring(sample)), "not flagged: \(sample)")
  }

  @Test(arguments: [
    ".foregroundStyle(Tone.supportingText)", "StatusLabel(StatusTables.targetStatus(.known(.ok)))",
    "let fill = StatusTables.targetStatus(status).tone", "// Tone.ok in a comment", "let toneless = 1",
  ])
  func allows(_ sample: String) throws {
    #expect(try !Self.violates(Substring(sample)), "flagged: \(sample)")
  }
}
