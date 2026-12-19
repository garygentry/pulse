import Foundation
import Testing
import UIKit
import PulseKit
@testable import StatusUI

/// Decoded `web-status-tables.json`, format version 2.
struct WebStatusTables: Decodable {
  struct Entry: Decodable, Equatable { let icon: String; let label: String; let tone: String; let variant: String }
  let formatVersion: Int
  let maps: [String: [String: Entry]]
  /// Indirection name → domain key → `targetStatus` key.
  let indirections: [String: [String: String]]
}

/// One pinned indirection: its name in the pin, the Swift function's domain raw values, and the function applied to
/// each known domain value.
enum IndirectionCase: String, CaseIterable, Sendable, CustomTestStringConvertible {
  case health, ruleHealth, coverage, declaredScrape, scrapeHealth, findingSeverity, swimRow

  nonisolated static let all: [IndirectionCase] = allCases

  var testDescription: String { rawValue }

  /// Domain raw value → the Swift function's result for that value.
  var swift: [String: TargetStatus] {
    func table<K: RawRepresentable<String>>(_ keys: [K], _ fn: (K) -> TargetStatus) -> [String: TargetStatus] {
      Dictionary(uniqueKeysWithValues: keys.map { ($0.rawValue, fn($0)) })
    }
    switch self {
    case .health: return table(HealthState.allCases) { StatusTables.health(.known($0)) }
    case .ruleHealth: return table(RuleHealth.allCases) { StatusTables.ruleHealth(.known($0)) }
    case .coverage: return table(HostCoverageKey.allCases) { StatusTables.coverage($0) }
    case .declaredScrape: return table(DeclaredScrapeState.allCases) { StatusTables.declaredScrape(.known($0)) }
    case .scrapeHealth: return table(DeclaredScrapeHealth.allCases) { StatusTables.scrapeHealth(.known($0)) }
    case .findingSeverity: return table(FindingSeverity.allCases) { StatusTables.findingSeverity(.known($0)) }
    case .swimRow: return table(AlertSeverityKey.allCases) { StatusTables.swimRow($0) }
    }
  }
}

@Suite("Status tables equal the web pin")
struct StatusTableParityTests {
  static func load() throws -> WebStatusTables {
    let url = try #require(StatusUIResources.webStatusTablesURL, "web-status-tables.json missing from StatusUI bundle")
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
    #expect(tables.formatVersion == 2)
    #expect(Set(tables.maps.keys) == ["targetStatus", "alertSeverity", "alertState", "alertInterval"])
    #expect(Set(tables.indirections.keys)
            == ["health", "ruleHealth", "coverage", "declaredScrape", "scrapeHealth", "findingSeverity", "swimRow"])
    #expect(Set(tables.indirections.keys) == Set(IndirectionCase.allCases.map(\.rawValue)))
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

  @Test func alertInterval() throws {
    let web = try #require(try Self.load().maps["alertInterval"])
    #expect(Set(web.keys) == Set(AlertIntervalKey.allCases.map(\.rawValue)))
    for key in AlertIntervalKey.allCases {
      try Self.expectEqual(StatusTables.entry(key), try #require(web[key.rawValue]), "alertInterval.\(key)")
    }
  }

  @Test(arguments: IndirectionCase.all) func indirections(_ indirection: IndirectionCase) throws {
    let web = try #require(try Self.load().indirections[indirection.rawValue], "indirection \(indirection) not pinned")
    let swift = indirection.swift
    #expect(Set(swift.keys) == Set(web.keys), "\(indirection): domain")
    for (key, status) in swift {
      #expect(status.rawValue == web[key], "\(indirection).\(key)")
    }
    let statuses = Set(TargetStatus.allCases.map(\.rawValue))
    for (key, value) in web {
      #expect(statuses.contains(value), "\(indirection).\(key): \(value) is not a TargetStatus")
    }
  }

  @Test func indirectionFallbacks() {
    #expect(StatusTables.health(.unknown("x")) == .unknown)
    #expect(StatusTables.declaredScrape(.unknown("x")) == .unknown)
    #expect(StatusTables.findingSeverity(.unknown("x")) == .unknown)
    #expect(StatusTables.ruleHealth(.unknown("x")) == .unknown)
    #expect(StatusTables.scrapeHealth(.unknown("x")) == .unknown)
    #expect(StatusTables.interval(state: .unknown("x"), severity: .critical)
            == StatusTables.interval(state: .known(.failed), severity: .critical))
    #expect(StatusTables.intervalKey(state: .unknown("x"), severity: .warning) == .failed)
    #expect(StatusTables.intervalKey(state: .known(.firing), severity: .warning) == .warning)
    #expect(StatusTables.interval(state: .known(.firing), severity: .info)
            == StatusTables.alertSeverity("info"))
  }

  /// Expected app-only rows: tone, icon, variant, English label.
  static let availabilityRows: [AvailabilityState: (Tone, LucideIcon, StatusVariant, String)] = [
    .current: (.ok, .circleCheck, .soft, "Current"),
    .stale: (.warn, .clock, .soft, "Stale"),
    .unavailable: (.danger, .circleX, .soft, "Unavailable"),
    .notConfigured: (.neutral, .circleMinus, .outline, "Not configured"),
  ]
  static let silenceRows: [SilenceState: (Tone, LucideIcon, StatusVariant, String)] = [
    .active: (.info, .bell, .soft, "Active"),
    .pending: (.pending, .clock, .soft, "Pending"),
    .expired: (.neutral, .circleMinus, .outline, "Expired"),
  ]

  static func expectRow(_ entry: StatusTableEntry, _ row: (Tone, LucideIcon, StatusVariant, String)?,
                        _ where_: String) throws {
    let row = try #require(row, "\(where_): no expected row")
    #expect(entry.tone == row.0, "\(where_): tone")
    #expect(entry.icon == row.1, "\(where_): icon")
    #expect(entry.variant == row.2, "\(where_): variant")
    #expect(english(entry.label) == row.3, "\(where_): label")
  }

  @Test func appOnlyTables() throws {
    let tables = try Self.load()
    let pinned = Set(tables.maps.keys).union(tables.indirections.keys)
    #expect(!pinned.contains("availability"))
    #expect(!pinned.contains("silence"))
    #expect(!pinned.contains("checkResult"))
    #expect(Set(Self.availabilityRows.keys) == Set(AvailabilityState.allCases))
    for state in AvailabilityState.allCases {
      try Self.expectRow(StatusTables.entry(state), Self.availabilityRows[state], "availability.\(state)")
      #expect(StatusTables.availability(.known(state)) == StatusTables.entry(state).presentation)
    }
    #expect(Set(Self.silenceRows.keys) == Set(SilenceState.allCases))
    for state in SilenceState.allCases {
      try Self.expectRow(StatusTables.entry(state), Self.silenceRows[state], "silence.\(state)")
      #expect(StatusTables.silence(.known(state)) == StatusTables.entry(state).presentation)
    }
    #expect(StatusTables.checkResult(nil) == .unknown)
    #expect(StatusTables.checkResult(true) == .ok)
    #expect(StatusTables.checkResult(false) == .critical)
    #expect(StatusTables.availability(.unknown("x")) == StatusTables.availability(.known(.unavailable)))
    #expect(StatusTables.silence(.unknown("x")) == StatusTables.silence(.known(.expired)))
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
