import Foundation
import Testing
import PulseTestSupport

/// AppShell shows text only through `ShellStrings`: no other AppShell source passes a string literal to a display
/// API or builds a localized resource itself. `Text(verbatim:)` (diagnostic identifiers, empty placeholders) and
/// identifiers, symbol names and log messages are not display text and are not matched.
@Suite("AppShell display text comes from ShellStrings", .tags(.sourceScan))
struct DisplayLiteralTests {
  static let scanned = "Packages/PulseApp/Sources/AppShell"
  /// The one file allowed to hold display literals.
  static let exempt = "Packages/PulseApp/Sources/AppShell/Status/ShellStrings.swift"

  static let rules: [(name: String, pattern: String)] = [
    ("literal passed to a SwiftUI view",
     #"\b(Text|Label|Button|Toggle|Section|LabeledContent|Link|Tab|Menu|Picker|TextField|SecureField|ContentUnavailableView)\s*\(\s*""#),
    ("literal passed to a display modifier",
     #"\.(navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue|alert|confirmationDialog|help|badge|searchable)\s*\(\s*""#),
    ("literal accessibility action name", #"\.accessibilityAction\s*\(\s*named\s*:\s*""#),
    ("localized resource outside ShellStrings", #"\bLocalizedStringResource\s*\(\s*""#),
    ("localized string outside ShellStrings", #"\bString\s*\(\s*localized\s*:\s*""#),
    ("localized string key", #"\bLocalizedStringKey\s*\(\s*""#),
  ]

  /// The compiled rules. A pattern that fails to compile is a test failure, not a skip.
  static func compiled() throws -> [(name: String, regex: Regex<AnyRegexOutput>)] {
    try rules.map { (name: $0.name, regex: try Regex($0.pattern)) }
  }

  static func violations(in line: Substring, rules: [(name: String, regex: Regex<AnyRegexOutput>)]) -> [String] {
    let trimmed = line.drop { $0 == " " || $0 == "\t" }
    if trimmed.hasPrefix("//") { return [] }
    // Cheap prefilter: every rule needs a double quote on the line.
    guard line.contains("\"") else { return [] }
    return rules.compactMap { rule in (try? rule.regex.firstMatch(in: line)) != nil ? rule.name : nil }
  }

  static func violations(in line: Substring) throws -> [String] { violations(in: line, rules: try compiled()) }

  @Test func noDisplayLiteralOutsideShellStrings() throws {
    var scannedFiles = 0
    var found: [String] = []
    let rules = try Self.compiled()
    for file in try SourceTree.swiftFiles(under: Self.scanned) where file.path != Self.exempt {
      scannedFiles += 1
      for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        for name in Self.violations(in: line, rules: rules) { found.append("\(file.path):\(i + 1): \(name): \(line)") }
      }
    }
    #expect(scannedFiles > 10, "the scan found too few AppShell files (\(scannedFiles))")
    #expect(found.isEmpty, "display literals outside ShellStrings:\n\(found.joined(separator: "\n"))")
  }

  @Test("The scan flags display literals", arguments: [
    #"Text("Servers")"#, #"Label("Retry", systemImage: "arrow.clockwise")"#, #"Button("OK") { }"#,
    #".navigationTitle("Overview")"#, #".accessibilityLabel("Server")"#, #".accessibilityHint( "Opens")"#,
    #".accessibilityAction(named: "Rename") { }"#, #"Text("\(count) servers")"#,
    #"LocalizedStringResource("x.y", defaultValue: "Y")"#, #"String(localized: "x.y")"#,
    #"Section("Header") { }"#,
  ])
  func flags(_ sample: String) throws {
    #expect(try !Self.violations(in: Substring(sample)).isEmpty, "not flagged: \(sample)")
  }

  @Test("The scan allows non-display strings", arguments: [
    #"Text(verbatim: "abc123")"#, #"Text(ShellStrings.stateLive)"#, #"Text(parts.joined(separator: ", "))"#,
    #".accessibilityIdentifier("home.state")"#, #"Image(systemName: "bell")"#, #"case .alerts: "bell""#,
    #"logger.notice("route.received kind=\(kind, privacy: .public)")"#, #"// Text("a comment")"#,
    #"Button(action: retry) { Text(ShellStrings.retry) }"#, #"String(localized: state.presentation.label)"#,
  ])
  func allows(_ sample: String) throws {
    #expect(try Self.violations(in: Substring(sample)).isEmpty, "flagged: \(sample)")
  }
}

/// Every string key a module's sources name exists in that module's string catalog with an English value.
@Suite("String catalogs are complete", .tags(.sourceScan))
struct StringCatalogTests {
  struct Module: Sendable, CustomTestStringConvertible {
    let name: String
    var sources: String { "Packages/PulseApp/Sources/\(name)" }
    var catalog: String { "Packages/PulseApp/Sources/\(name)/Resources/Localizable.xcstrings" }
    var testDescription: String { name }
  }

  static let modules = [Module(name: "Settings"), Module(name: "Diagnostics"), Module(name: "AppShell")]

  /// Keys named by literal-key initialisers: `LocalizedStringResource("key", …)` and `String(localized: "key", …)`,
  /// including calls whose key sits on the next line.
  static func keys(in text: String) throws -> Set<String> {
    let pattern = try Regex(#"(?:LocalizedStringResource\(|String\(localized:)\s*"((?:[^"\\]|\\.)*)""#)
    return Set(text.matches(of: pattern).compactMap { match in match.output[1].substring.map(String.init) })
  }

  /// The catalog's keys that carry a non-empty English value.
  static func englishKeys(in catalog: String) throws -> (all: Set<String>, english: Set<String>) {
    let json = try #require(try JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
    let strings = try #require(json["strings"] as? [String: Any])
    let english = strings.compactMap { key, value -> String? in
      let entry = value as? [String: Any]
      let en = (entry?["localizations"] as? [String: Any])?["en"] as? [String: Any]
      let unit = en?["stringUnit"] as? [String: Any]
      return ((unit?["value"] as? String)?.isEmpty == false) ? key : nil
    }
    return (Set(strings.keys), Set(english))
  }

  @Test("Every key used in the module is in its catalog", arguments: modules)
  func everyKeyIsInTheCatalog(_ module: Module) throws {
    var used = Set<String>()
    for file in try SourceTree.swiftFiles(under: module.sources) { used.formUnion(try Self.keys(in: file.text)) }
    #expect(used.count >= 10, "too few keys found in \(module.name) (\(used.count)); is the scan pattern stale?")
    let catalog = try Self.englishKeys(in: try SourceTree.read(module.catalog))
    let missing = used.subtracting(catalog.all).sorted()
    let untranslated = used.intersection(catalog.all).subtracting(catalog.english).sorted()
    #expect(missing.isEmpty, "\(module.name) keys missing from \(module.catalog): \(missing)")
    #expect(untranslated.isEmpty, "\(module.name) keys with no English value: \(untranslated)")
  }

  @Test func keyScanFindsMultiLineAndFormatKeys() throws {
    let sample = """
      LocalizedStringResource("a.one", defaultValue: "One")
      LocalizedStringResource(
        "a.two \\(name)", defaultValue: "Two")
      String(localized: "a.three", bundle: .module)
      Text(verbatim: "not.a.key")
      """
    #expect(try Self.keys(in: sample) == ["a.one", #"a.two \(name)"#, "a.three"])
  }
}
