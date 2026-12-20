import Foundation
import Testing
import PulseTestSupport

/// Each screen module shows text only through its strings file: no other source in the module passes a string
/// literal to a display API or builds a localized resource itself. `Text(verbatim:)` (diagnostic identifiers, empty
/// placeholders) and identifiers, symbol names and log messages are not display text and are not matched.
@Suite("Screen display text comes from each module's strings file", .tags(.sourceScan))
struct DisplayLiteralTests {
  struct Module: Sendable, CustomTestStringConvertible {
    let name: String
    /// The one file allowed to hold display literals, relative to the module's sources.
    let exempt: String
    /// The fewest files the scan must reach, so a moved or renamed directory cannot pass by scanning nothing.
    let minimumFiles: Int
    var scanned: String { "Packages/PulseApp/Sources/\(name)" }
    var exemptPath: String { "\(scanned)/\(exempt)" }
    var testDescription: String { name }
  }

  static let modules = [
    Module(name: "AppShell", exempt: "Status/ShellStrings.swift", minimumFiles: 11),
    Module(name: "StatusUI", exempt: "StatusUIStrings.swift", minimumFiles: 5),
    Module(name: "Settings", exempt: "SettingsStrings.swift", minimumFiles: 1),
    Module(name: "Diagnostics", exempt: "DiagnosticsModel.swift", minimumFiles: 1),
    Module(name: "Monitoring", exempt: "Strings/MonitoringStrings.swift", minimumFiles: 20),
    Module(name: "Notifications", exempt: "Strings/NotificationsStrings.swift", minimumFiles: 15),
    Module(name: "Glance", exempt: "Strings/GlanceStrings.swift", minimumFiles: 10),
    Module(name: "GlanceWidgetsUI", exempt: "Strings/GlanceWidgetsStrings.swift", minimumFiles: 10),
  ]

  static let rules: [(name: String, pattern: String)] = [
    ("literal passed to a SwiftUI view",
     #"\b(Text|Label|Button|Toggle|Section|LabeledContent|Link|Tab|Menu|Picker|TextField|SecureField|ContentUnavailableView)\s*\(\s*""#),
    ("literal passed to a display modifier",
     #"\.(navigationTitle|accessibilityLabel|accessibilityHint|accessibilityValue|alert|confirmationDialog|help|badge|searchable)\s*\(\s*""#),
    ("literal accessibility action name", #"\.accessibilityAction\s*\(\s*named\s*:\s*""#),
    ("localized resource outside the strings file", #"\bLocalizedStringResource\s*\(\s*""#),
    ("localized string outside the strings file", #"\bString\s*\(\s*localized\s*:\s*""#),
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

  @Test("No display literal outside the module's strings file", arguments: modules)
  func noDisplayLiteralOutsideStringsFile(_ module: Module) throws {
    var scannedFiles = 0
    var found: [String] = []
    let rules = try Self.compiled()
    for file in try SourceTree.swiftFiles(under: module.scanned) where file.path != module.exemptPath {
      scannedFiles += 1
      for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
        for name in Self.violations(in: line, rules: rules) { found.append("\(file.path):\(i + 1): \(name): \(line)") }
      }
    }
    #expect(scannedFiles >= module.minimumFiles, "the scan found too few \(module.name) files (\(scannedFiles))")
    #expect(found.isEmpty, "display literals outside \(module.exemptPath):\n\(found.joined(separator: "\n"))")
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

  static let modules = [
    Module(name: "Settings"), Module(name: "Diagnostics"), Module(name: "AppShell"), Module(name: "Onboarding"),
    Module(name: "Notifications"), Module(name: "StatusUI"), Module(name: "Glance"),
    Module(name: "GlanceWidgetsUI"),
  ]

  /// Keys named by literal-key initialisers: `LocalizedStringResource("key", …)`, `String(localized: "key", …)` and
  /// `Text("key", bundle: .module)`, including calls whose key sits on the next line. An interpolation in a key
  /// (`"x.y \(name)"`) becomes the catalog's `%@` placeholder, as the localized-string interpolation writes it.
  static func keys(in text: String) throws -> Set<String> {
    let patterns = [
      try Regex(#"(?:LocalizedStringResource\(|String\(localized:)\s*"((?:[^"\\]|\\.)*)""#),
      try Regex(#"\bText\(\s*"((?:[^"\\]|\\.)*)"\s*,\s*bundle:\s*\.module\b"#),
    ]
    let interpolation = try Regex(#"\\\([^)]*\)"#)
    return Set(patterns.flatMap { pattern in
      text.matches(of: pattern).compactMap { match in
        match.output[1].substring.map { String($0).replacing(interpolation, with: "%@") }
      }
    })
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
    #expect(try Self.keys(in: sample) == ["a.one", "a.two %@", "a.three"])
  }

  @Test func keyScanFindsTextBundleKeys() throws {
    let sample = """
      Text("b.one", bundle: .module)
      .navigationTitle(Text("b.two", bundle: .module))
      Text(
        "b.three", bundle: .module)
      LocalizedStringResource("b.four \\(nickname)", bundle: OnboardingResources.strings)
      Text("not.a.key")
      Text(verbatim: "not.a.key.either")
      Text(title, bundle: .module)
      """
    #expect(try Self.keys(in: sample) == ["b.one", "b.two", "b.three", "b.four %@"])
  }
}
