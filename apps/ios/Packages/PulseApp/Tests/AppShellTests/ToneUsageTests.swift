import Foundation
import Testing
import PulseTestSupport

@Suite("Colours come from tones only", .tags(.sourceScan))
struct ToneUsageTests {
  /// Directories scanned (relative to apps/ios): every UI module and the app target.
  static let scanned = [
    "Packages/PulseApp/Sources/StatusUI", "Packages/PulseApp/Sources/AppShell", "Packages/PulseApp/Sources/Onboarding",
    "Packages/PulseApp/Sources/Diagnostics", "Packages/PulseApp/Sources/Settings",
    "Packages/PulseApp/Sources/DebugSupport", "Packages/PulseApp/Sources/Monitoring",
    "Packages/PulseApp/Sources/GlanceWidgetsUI", "Packages/PulseApp/Sources/Glance", "Pulse", "PulseWidgets",
  ]
  /// The only place colour literals and asset colour lookups may appear.
  static let exempt = "Packages/PulseApp/Sources/StatusUI/"

  static let palette = "red|orange|yellow|green|mint|teal|cyan|blue|indigo|purple|pink|brown|gray|grey|black|white"
  static let rules: [(name: String, pattern: String)] = [
    ("component colour initialiser", #"\b(UI)?Color\s*\(\s*(red|hue|white|displayP3Red)\s*:"#),
    ("colour-space initialiser", #"\bColor\s*\(\s*\.(sRGB|sRGBLinear|displayP3)\b"#),
    ("colour literal", #"#colorLiteral"#),
    ("hex colour helper", #"\b(UI)?Color\s*\(\s*hex\s*:"#),
    ("asset colour lookup outside StatusUI", #"\b(UI)?Color\s*\(\s*"[^"]*"\s*(,|\))"#),
    ("fixed palette colour", #"\b(UI)?Color\.(system)?(?i:\#(palette))\b"#),
    ("fixed palette colour in a style modifier",
     #"\.(foregroundStyle|foregroundColor|tint|background|fill|stroke|border|shadow)\s*\(\s*\.(\#(palette))\b"#),
  ]

  /// The names of the rules `line` breaks. A pattern that fails to compile is a test failure, not a skip.
  static func violations(in line: Substring) throws -> [String] {
    try rules.compactMap { rule in try Regex(rule.pattern).firstMatch(in: line) != nil ? rule.name : nil }
  }

  @Test func noDirectColours() throws {
    var scannedFiles = 0
    var found: [String] = []
    for dir in Self.scanned {
      for file in try SourceTree.swiftFiles(under: dir) where !file.path.hasPrefix(Self.exempt) {
        scannedFiles += 1
        for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
          for name in try Self.violations(in: line) {
            found.append("\(file.path):\(i + 1): \(name)")
          }
        }
      }
    }
    #expect(scannedFiles > 0, "no Swift files scanned: the roots moved")
    #expect(found.isEmpty, "use a Tone accessor or a semantic system colour:\n\(found.joined(separator: "\n"))")
  }

  @Test func scanReachesComponents() throws {
    let files = try Self.scanned.flatMap { try SourceTree.swiftFiles(under: $0) }.map(\.path)
    #expect(files.contains("Packages/PulseApp/Sources/StatusUI/StatusLabel.swift"))
    #expect(files.contains { $0.hasPrefix(Self.exempt) })
    #expect(files.contains("Packages/PulseApp/Sources/AppShell/Status/ConnectionStatePresentation.swift"),
            "the scan no longer reaches AppShell's own status files")
  }

  @Test func scansMonitoring() throws {
    let files = try Self.scanned.flatMap { try SourceTree.swiftFiles(under: $0) }.map(\.path)
    #expect(files.contains { $0.contains("/Sources/Monitoring/") }, "the scan does not reach Sources/Monitoring")
  }

  static let flagged: [String] = [
    "let c = Color(red: 1, green: 0, blue: 0)",
    "UIColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1)",
    "Color(hue: 0.5, saturation: 1, brightness: 1)",
    "UIColor(hue: 0.5, saturation: 1, brightness: 1, alpha: 1)",
    "Color(white: 0.5)",
    "UIColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)",
    "Color(.sRGB, red: 1, green: 0, blue: 0)",
    "Color(.sRGBLinear, white: 1)",
    "Color(.displayP3, red: 1, green: 0, blue: 0)",
    "Color(#colorLiteral(red: 1, green: 0, blue: 0, alpha: 1))",
    "Color(hex: 0xff0000)",
    "Color(\"Brand\")",
    "Color(\"Brand\", bundle: .module)",
    "Text(x).foregroundStyle(Color.red)",
    "UIColor.systemBlue",
    "Color.Green",
    ".foregroundStyle(.red)",
    ".background(.white)",
    ".tint(.orange)",
  ]

  static let allowed: [String] = [
    ".foregroundStyle(.primary)",
    ".foregroundStyle(.secondary)",
    ".background(.regularMaterial)",
    "Color(.systemBackground)",
    "Color.primary",
    "tone.foreground",
    ".tint(.accentColor)",
    "let redacted = true",
  ]

  @Test(arguments: flagged) func rulesFlag(_ sample: String) throws {
    #expect(try !Self.violations(in: sample[...]).isEmpty, "not flagged: \(sample)")
  }

  @Test(arguments: allowed) func rulesAllow(_ sample: String) throws {
    #expect(try Self.violations(in: sample[...]).isEmpty, "flagged: \(sample)")
  }
}
