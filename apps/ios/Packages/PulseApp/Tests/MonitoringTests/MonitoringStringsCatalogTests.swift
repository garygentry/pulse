import Foundation
import MonitoringCore
import PulseKit
import PulseTestSupport
import Testing
@testable import Monitoring

/// Every `MonitoringStrings` key has an English catalog value, no source passes a literal to `Text`, and the pinned
/// history and bundle messages resolve to the web's text.
@Suite("MonitoringStrings and its catalog agree")
struct MonitoringStringsCatalogTests {
  static let sources = "Packages/PulseApp/Sources/Monitoring"
  static let stringsFile = "Packages/PulseApp/Sources/Monitoring/Strings/MonitoringStrings.swift"
  static let catalogFile = "Packages/PulseApp/Sources/Monitoring/Resources/Localizable.xcstrings"

  /// Keys of every literal-key `LocalizedStringResource` initialiser in `text`.
  static func keys(in text: String) throws -> [String] {
    let pattern = try Regex(#"LocalizedStringResource\(\s*"((?:[^"\\]|\\.)*)""#)
    return text.matches(of: pattern).compactMap { $0.output[1].substring.map(String.init) }
  }

  /// Catalog keys with a non-empty English value, either a plain string unit or every plural variation.
  static func englishKeys(in catalog: String) throws -> Set<String> {
    let json = try #require(try JSONSerialization.jsonObject(with: Data(catalog.utf8)) as? [String: Any])
    let strings = try #require(json["strings"] as? [String: Any])
    func value(_ unit: Any?) -> String? { ((unit as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String }
    return Set(strings.compactMap { key, entry -> String? in
      let en = ((entry as? [String: Any])?["localizations"] as? [String: Any])?["en"]
      if let text = value(en), !text.isEmpty { return key }
      let plural = (((en as? [String: Any])?["variations"] as? [String: Any])?["plural"] as? [String: Any]) ?? [:]
      let values = plural.values.map(value)
      return !values.isEmpty && values.allSatisfy { $0?.isEmpty == false } ? key : nil
    })
  }

  /// `true` when `line` passes a string literal to `Text` (not `Text(verbatim:)`).
  static func hasTextLiteral(_ line: Substring) throws -> Bool {
    let trimmed = line.drop { $0 == " " || $0 == "\t" }
    if trimmed.hasPrefix("//") { return false }
    return try Regex(#"\bText\(\s*""#).firstMatch(in: line) != nil
  }

  @Test func everyKeyHasEnglish() throws {
    let files = try SourceTree.swiftFiles(under: Self.sources).filter { $0.path == Self.stringsFile }
    #expect(files.count == 1, "MonitoringStrings.swift not found at \(Self.stringsFile)")
    let used = try files.flatMap { try Self.keys(in: $0.text) }
    #expect(used.count >= 70, "too few keys found (\(used.count)); is the scan pattern stale?")
    #expect(Set(used).count == used.count, "a key is declared twice")
    let english = try Self.englishKeys(in: try SourceTree.read(Self.catalogFile))
    let missing = Set(used).subtracting(english).sorted()
    #expect(missing.isEmpty, "keys with no English value in the catalog:\n\(missing.joined(separator: "\n"))")
  }

  @Test func noTextLiteral() throws {
    var scanned = 0
    var found: [String] = []
    for file in try SourceTree.swiftFiles(under: Self.sources) {
      scanned += 1
      for (i, line) in file.text.split(separator: "\n", omittingEmptySubsequences: false).enumerated()
      where try Self.hasTextLiteral(line) {
        found.append("\(file.path):\(i + 1): \(line.trimmingCharacters(in: .whitespaces))")
      }
    }
    #expect(scanned > 0, "no Monitoring sources scanned: the path moved")
    #expect(found.isEmpty, "use MonitoringStrings or Text(verbatim:):\n\(found.joined(separator: "\n"))")
  }

  @Test(arguments: [#"Text("x")"#, #"Label { Text( "Filters") }"#])
  func flagsTextLiteral(_ sample: String) throws { #expect(try Self.hasTextLiteral(Substring(sample))) }

  @Test(arguments: [#"Text(verbatim: "x")"#, #"Text(MonitoringStrings.done)"#, #"// Text("x")"#])
  func allowsNonLiteral(_ sample: String) throws { #expect(try !Self.hasTextLiteral(Substring(sample))) }

  /// `(code, text)` pairs of the copy file's `historyMessages` area, split into history codes and bundle kinds.
  static func historyMessages() throws -> [(id: String, arg: String, text: String)] {
    let url = try #require(Bundle.module.url(forResource: "web-monitoring-copy", withExtension: "json"))
    let json = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    let cases = try #require((json["cases"] as? [String: Any])?["historyMessages"] as? [[String: Any]])
    return cases.compactMap { item in
      guard let id = item["id"] as? String, let args = item["args"] as? [String: Any],
            let text = (item["expected"] as? [String: Any])?["text"] as? String,
            let arg = (args["code"] ?? args["kind"]) as? String else { return nil }
      return (id, arg, text)
    }
  }

  @Test func historyAndBundleMessagesMatchTheWeb() throws {
    let messages = try Self.historyMessages()
    #expect(messages.count == 18)
    for message in messages {
      let resolved: String
      if message.id.hasPrefix("bundleError/") {
        let raw = message.arg.dropFirst("ESTATE_BUNDLE_".count).lowercased()
        let kind = try #require(BundleErrorKind(rawValue: raw), "unknown bundle kind \(message.arg)")
        resolved = String(localized: MonitoringStrings.bundleError(kind: .known(kind)))
      } else {
        resolved = String(localized: MonitoringStrings.historyError(code: message.arg))
      }
      #expect(resolved == message.text, "\(message.id)")
    }
    #expect(String(localized: MonitoringStrings.historyError(code: "SOMETHING_NEW")) == "History unavailable")
    #expect(String(localized: MonitoringStrings.bundleError(kind: .unknown("future")))
      == "Estate bundle failed to load")
  }

  @Test func pinnedTemplatesResolve() {
    #expect(String(localized: MonitoringStrings.sourceStale("Alertmanager", "2026-03-01 12:00:00 UTC"))
      == "Alertmanager data is stale — last updated 2026-03-01 12:00:00 UTC")
    #expect(String(localized: MonitoringStrings.sourceUnreachable("Alertmanager", "2026-03-01 12:00:00 UTC"))
      == "Alertmanager unreachable — showing data as of 2026-03-01 12:00:00 UTC")
    #expect(String(localized: MonitoringStrings.sourceNotConfigured("Alertmanager")) == "Alertmanager is not configured")
    #expect(String(localized: MonitoringStrings.sourceCurrent("Alertmanager")) == "Alertmanager data is current")
    #expect(String(localized: MonitoringStrings.timeWithFallback("2026-03-01 12:00:00 UTC"))
      == "2026-03-01 12:00:00 UTC (TZ not configured — showing UTC)")
    #expect(String(localized: MonitoringStrings.lastGood("x")) == "Last good x")
    #expect(String(localized: MonitoringStrings.evidenceStale("Last good x")) == "Stale — Last good x")
    #expect(String(localized: MonitoringStrings.evidenceNotCurrent("Last good x")) == "Not current — Last good x")
    #expect(String(localized: MonitoringStrings.pausedWindowOutOfHistory(range: "24h"))
      == "History is only available for the latest 24h; the paused window is older")
    #expect(String(localized: MonitoringStrings.noRationale) == "— (no rationale recorded)")
    #expect(String(localized: MonitoringStrings.tzFallbackMarker) == EstateClock.fallbackMarker)
    #expect(String(localized: MonitoringStrings.coverageUnavailableMessage) == OverviewSummary.coverageUnavailableMessage)
    #expect(String(localized: MonitoringStrings.mayBeIncomplete(12)) == "May be incomplete — showing 12")
  }
}
