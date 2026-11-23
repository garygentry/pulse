import Foundation
import Testing
import PulseTestSupport

/// MonitoringCore is pure, SwiftUI-free logic: its sources import only Foundation and PulseKit and never name a
/// presentation type (status is returned as `TargetStatus`, keys and copy keys; the screens map it to tones).
/// The test target may `@testable import` only MonitoringCore.
///
/// Non-goals: transitive dependencies (the package manifest declares them) and `canImport` re-exports.
@Suite("MonitoringCore import rules")
struct MonitoringCoreImportTests {
  static let sources = "Packages/PulseKit/Sources/MonitoringCore"
  static let tests = "Packages/PulseKit/Tests/MonitoringCoreTests"
  static let allowedImports: Set<String> = ["Foundation", "PulseKit"]
  static let bannedSymbols = ["StatusPresentation", "Tone", "Color"]

  /// "path:line: imports X" for every import outside the allowed set.
  static func importViolations(in text: String, path: String) -> [String] {
    SourceTree.imports(in: text)
      .filter { !allowedImports.contains($0.module) }
      .map { "\(path):\($0.line): MonitoringCore must not import \($0.module)" }
  }

  /// "path:line: uses X" for every banned symbol used as a whole word in code (comments are ignored).
  static func symbolViolations(in text: String, path: String) -> [String] {
    text.components(separatedBy: "\n").enumerated().flatMap { index, line in
      let code = line.range(of: "//").map { String(line[..<$0.lowerBound]) } ?? line
      let words = Set(code.split { !($0.isLetter || $0.isNumber || $0 == "_") }.map(String.init))
      return bannedSymbols.filter(words.contains).map { "\(path):\(index + 1): MonitoringCore must not use \($0)" }
    }
  }

  /// Calls that read the clock, the device locale or zone, the process or the defaults: MonitoringCore is pure, so
  /// time, locale and zone enter only as arguments.
  static let nondeterministicSymbols = [
    "Date()", "ContinuousClock", "Locale.current", "TimeZone.current", "Calendar.current", "ProcessInfo",
    "UserDefaults",
  ]

  /// "path:line: uses X" for every nondeterministic symbol on a line that is not a `//` comment.
  static func determinismViolations(in text: String, path: String) -> [String] {
    text.components(separatedBy: "\n").enumerated().flatMap { index, line in
      if line.trimmingCharacters(in: .whitespaces).hasPrefix("//") { return [String]() }
      return nondeterministicSymbols.filter(line.contains)
        .map { "\(path):\(index + 1): MonitoringCore must not use \($0)" }
    }
  }

  /// "path:line: @testable import X" for every `@testable import` of a module other than MonitoringCore.
  static func testableViolations(in text: String, path: String) -> [String] {
    text.split(separator: "\n", omittingEmptySubsequences: false).enumerated().compactMap { index, line in
      guard let match = line.firstMatch(of: /^\s*@testable\s+import\s+([A-Za-z_][A-Za-z0-9_]*)/),
            match.1 != "MonitoringCore" else { return nil }
      return "\(path):\(index + 1): @testable import \(match.1)"
    }
  }

  @Test("MonitoringCore sources import only Foundation and PulseKit")
  func importsOnlyFoundationAndPulseKit() throws {
    let files = try SourceTree.swiftFiles(under: Self.sources)
    #expect(!files.isEmpty, "no Swift files under \(Self.sources)")
    for file in files {
      for violation in Self.importViolations(in: file.text, path: file.path) {
        Issue.record(Comment(rawValue: violation))
      }
    }
  }

  @Test("MonitoringCore sources never name StatusPresentation, Tone or Color")
  func noPresentationSymbols() throws {
    let files = try SourceTree.swiftFiles(under: Self.sources)
    #expect(!files.isEmpty, "no Swift files under \(Self.sources)")
    for file in files {
      for violation in Self.symbolViolations(in: file.text, path: file.path) {
        Issue.record(Comment(rawValue: violation))
      }
    }
  }

  @Test("MonitoringCore sources never read the clock, device locale, zone, process or defaults")
  func deterministicSources() throws {
    let files = try SourceTree.swiftFiles(under: Self.sources)
    #expect(!files.isEmpty, "no Swift files under \(Self.sources)")
    for file in files {
      for violation in Self.determinismViolations(in: file.text, path: file.path) {
        Issue.record(Comment(rawValue: violation))
      }
    }
  }

  @Test("The determinism scan flags code lines and skips comment lines")
  func flagsNondeterminism() {
    let sample = """
      /// Never calls Date() or Locale.current.
      let now = Date()
      let zone = TimeZone.current
        // ProcessInfo is fine in a comment.
      let clock = ContinuousClock()
      let pinned = Locale(identifier: "en")
      """
    #expect(Self.determinismViolations(in: sample, path: "S.swift") == [
      "S.swift:2: MonitoringCore must not use Date()",
      "S.swift:3: MonitoringCore must not use TimeZone.current",
      "S.swift:5: MonitoringCore must not use ContinuousClock",
    ])
  }

  @Test("MonitoringCoreTests @testable-imports only MonitoringCore")
  func testableImportsOnlyMonitoringCore() throws {
    let files = try SourceTree.swiftFiles(under: Self.tests)
    #expect(!files.isEmpty, "no Swift files under \(Self.tests)")
    for file in files {
      for violation in Self.testableViolations(in: file.text, path: file.path) {
        Issue.record(Comment(rawValue: violation))
      }
    }
  }

  // MARK: Negative fixtures

  @Test("The scanners flag forbidden imports, presentation symbols and foreign @testable imports")
  func flagsViolations() {
    // Built with `at` so this file's own lines never look like a `@testable import` to the scan above.
    let at = "@"
    let sample = """
      import Foundation
      import PulseKit
      import SwiftUI
      #if DEBUG
        import OSLog
      #endif
      let tone: Tone = .ok
      // A comment may mention Color and StatusPresentation.
      let presentation = StatusPresentation.none
      let toneName = "Toned"
      \(at)testable import PulseKit
      \(at)testable import MonitoringCore
      """
    #expect(Self.importViolations(in: sample, path: "S.swift") == [
      "S.swift:3: MonitoringCore must not import SwiftUI",
      "S.swift:5: MonitoringCore must not import OSLog",
      "S.swift:12: MonitoringCore must not import MonitoringCore",
    ])
    #expect(Self.symbolViolations(in: sample, path: "S.swift") == [
      "S.swift:7: MonitoringCore must not use Tone",
      "S.swift:9: MonitoringCore must not use StatusPresentation",
    ])
    #expect(Self.testableViolations(in: sample, path: "S.swift") == ["S.swift:11: @testable import PulseKit"])
  }
}
