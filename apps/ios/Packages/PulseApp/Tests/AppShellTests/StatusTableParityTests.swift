import Foundation
import Testing
import UIKit
import PulseKit
@testable import AppShell

/// Decoded `web-status-tables.json`.
struct WebStatusTables: Decodable {
  struct Entry: Decodable, Equatable { let icon: String; let label: String; let tone: String; let variant: String }
  let formatVersion: Int
  let maps: [String: [String: Entry]]
}

@Suite("Status tables equal the web pin")
struct StatusTableParityTests {
  static func load() throws -> WebStatusTables {
    let url = try #require(AppShellResources.webStatusTablesURL, "web-status-tables.json missing from AppShell bundle")
    return try JSONDecoder().decode(WebStatusTables.self, from: Data(contentsOf: url))
  }

  static func english(_ resource: LocalizedStringResource) -> String {
    var resource = resource
    resource.locale = Locale(identifier: "en")
    return String(localized: resource)
  }

  static func expectEqual(_ swift: StatusTableEntry, _ web: WebStatusTables.Entry, _ where_: String) throws {
    #expect(swift.tone.rawValue == web.tone, "\(where_): tone")
    #expect(english(swift.label) == web.label, "\(where_): label")
    #expect(swift.variant.rawValue == web.variant, "\(where_): variant")
    let icon = try #require(LucideIcon(rawValue: web.icon), "\(where_): web icon \(web.icon) has no LucideSymbolMap entry")
    #expect(swift.icon == icon, "\(where_): icon")
    #expect(swift.presentation.symbol == LucideSymbolMap.symbol(for: web.icon), "\(where_): symbol")
  }

  @Test func formatAndMapNames() throws {
    let tables = try Self.load()
    #expect(tables.formatVersion == 1)
    #expect(Set(tables.maps.keys) == ["targetStatus", "alertSeverity", "alertState"])
  }

  @Test func targetStatus() throws {
    let web = try #require(try Self.load().maps["targetStatus"])
    #expect(Set(web.keys) == Set(TargetStatus.allCases.map(\.rawValue)))
    for status in TargetStatus.allCases {
      try Self.expectEqual(StatusTables.entry(status), try #require(web[status.rawValue]), "targetStatus.\(status)")
    }
  }

  @Test func alertSeverity() throws {
    let web = try #require(try Self.load().maps["alertSeverity"])
    #expect(Set(web.keys) == Set(AlertSeverityKey.allCases.map(\.rawValue)))
    for key in AlertSeverityKey.allCases {
      try Self.expectEqual(StatusTables.entry(key), try #require(web[key.rawValue]), "alertSeverity.\(key)")
    }
  }

  @Test func alertState() throws {
    let web = try #require(try Self.load().maps["alertState"])
    #expect(Set(web.keys) == Set(AlertStateKey.allCases.map(\.rawValue)))
    for key in AlertStateKey.allCases {
      try Self.expectEqual(StatusTables.entry(key), try #require(web[key.rawValue]), "alertState.\(key)")
    }
  }

  @Test(arguments: LucideIcon.allCases) func everySymbolExists(_ icon: LucideIcon) {
    #expect(UIImage(systemName: icon.sfSymbol) != nil, "\(icon.rawValue) → \(icon.sfSymbol)")
  }

  @Test func normalisers() {
    #expect(StatusTables.alertSeverityKey("Critical") == .unknown)            // case-sensitive, like ===
    #expect(StatusTables.alertSeverityKey("") == .unknown)
    #expect(StatusTables.alertSeverityKey("info") == .info)
    #expect(StatusTables.alertStateKey(state: .unknown("pending"), severity: "warning") == .warning) // fallback firing
    #expect(StatusTables.alertStateKey(state: .known(.silenced), severity: "critical") == .suppressed)
    #expect(StatusTables.alertStateKey(state: .known(.inhibited), severity: "info") == .suppressed)
    #expect(StatusTables.alertStateKey(state: .known(.firing), severity: "page") == .unknown)
    #expect(StatusTables.targetStatus(.unknown("degraded")) == StatusTables.targetStatus(.known(.unknown)))
  }
}
