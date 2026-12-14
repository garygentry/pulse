import Foundation
import Testing
@testable import PulseKit
import PulseMock
import PulseTestSupport

/// One Swift fallback row.
struct FallbackRow: Sendable, Hashable, CustomStringConvertible {
  let group: String          // CONTRACT.md group name, e.g. "alert-state"
  let fallback: String       // raw value of contractFallback
  let members: Set<String>   // raw values of allCases
  let probe: @Sendable () -> Bool   // OpenEnum(unknown).resolved == contractFallback
  var description: String { group }
  static func == (l: Self, r: Self) -> Bool { l.group == r.group }
  func hash(into h: inout Hasher) { h.combine(group) }

  static func of<F: ContractFallback>(_: F.Type, group: String) -> FallbackRow {
    FallbackRow(group: group, fallback: F.contractFallback.rawValue,
                members: Set(F.allCases.map(\.rawValue)),
                probe: { OpenEnum<F>(rawValue: "x-unknown-future-value").resolved == F.contractFallback })
  }
}

enum ContractFallbackTable {
  /// Every `ContractFallback` type in PulseKit's wire models, keyed by its CONTRACT.md group.
  static let rows: [FallbackRow] = [
    .of(TargetStatus.self, group: "target-status"),
    .of(AvailabilityState.self, group: "availability-state"),
    .of(AlertState.self, group: "alert-state"),
    .of(RuleHealth.self, group: "rule-health"),
    .of(SilenceState.self, group: "silence-state"),
    .of(DeclaredScrapeHealth.self, group: "declared-scrape-health"),
    .of(DeclaredScrapeState.self, group: "declared-scrape-state"),
    .of(FindingSeverity.self, group: "finding-severity"),
    .of(HealthState.self, group: "health-state"),
    .of(Attribution.self, group: "attribution"),
    .of(IntervalState.self, group: "interval-state"),
    .of(HistorySeverity.self, group: "history-severity"),
    .of(PushAlertStatus.self, group: "push-alert-status"),
    .of(PushInterruptionLevel.self, group: "push-interruption-level"),
    .of(PushSeverity.self, group: "push-severity"),
    .of(PushTargetScreen.self, group: "push-target-screen"),
    .of(DeviceWriteDenialCode.self, group: "device-write-denial"),
    .of(MutationRefusalReason.self, group: "mutation-reason"),
    .of(AlertActivityStatus.self, group: "alert-activity-status"),
  ]
}

/// A "treat as" row parsed from CONTRACT.md "Enum fallbacks".
struct ContractFallbackDoc: Sendable, Hashable {
  let group: String
  let fallback: String
  /// Backticked member names from the row's "Known values" cell only; empty when the section has no such header
  /// (then `swiftMatchesContract` skips the member check). The "Fields" cell is never read as members.
  let members: Set<String>

  /// Parses the section. The header row (the first table row whose first cell has no backtick) is used to find the
  /// "Known values" column by its header text (case-insensitive), not by position. In each data row the group is the
  /// first backticked token of the first cell, the fallback is the backticked token after "treat as"
  /// (case-insensitive) in any cell, and the members are the backticked tokens of the "Known values" cell.
  static func parse(_ markdown: String) -> [ContractFallbackDoc] {
    var inSection = false, rows: [ContractFallbackDoc] = []
    var knownValuesColumn: Int? = nil, sawHeader = false
    let tick = /`([^`]+)`/
    let treatAs = /(?i)treat(?:ed)?\s+as\s+`([^`]+)`/
    for line in markdown.split(separator: "\n", omittingEmptySubsequences: false).map(String.init) {
      if line.hasPrefix("#") {
        inSection = line.localizedCaseInsensitiveContains("Enum fallbacks")
        knownValuesColumn = nil; sawHeader = false
        continue
      }
      guard inSection, line.hasPrefix("|"), !line.contains("---") else { continue }
      let cells = line.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
      guard let first = cells.first else { continue }
      guard let g = first.firstMatch(of: tick).map({ String($0.1) }) else {
        if !sawHeader {
          sawHeader = true
          knownValuesColumn = cells.firstIndex { $0.caseInsensitiveCompare("Known values") == .orderedSame }
        }
        continue
      }
      guard let fb = cells.lazy.compactMap({ $0.firstMatch(of: treatAs).map { String($0.1) } }).first else { continue }
      let members: [String] = knownValuesColumn.flatMap { i in
        i < cells.count ? cells[i].matches(of: tick).map { String($0.1) } : nil
      } ?? []
      rows.append(.init(group: g, fallback: fb, members: Set(members)))
    }
    return rows
  }
}

@Suite("Contract enum fallbacks", .tags(.fixtures))
struct ContractFallbackTableTests {
  static func doc() throws -> [ContractFallbackDoc] {
    let catalog = try FixtureCatalog.locate()
    let text = try String(contentsOf: catalog.resolvedRoot.appending(path: "CONTRACT.md"), encoding: .utf8)
    return ContractFallbackDoc.parse(text)
  }

  @Test("The CONTRACT.md fallback table is found and non-empty")
  func tableIsParsed() throws { #expect(try Self.doc().count >= ContractFallbackTable.rows.count) }

  @Test("Each Swift fallback equals CONTRACT.md", arguments: ContractFallbackTable.rows)
  func swiftMatchesContract(_ row: FallbackRow) throws {
    let doc = try #require(try Self.doc().first { $0.group == row.group }, "\(row.group) not in Enum fallbacks")
    #expect(row.fallback == doc.fallback)
    if !doc.members.isEmpty { #expect(row.members == doc.members) }
    #expect(row.probe())
  }

  @Test("Every \"treat as\" group in CONTRACT.md has a Swift ContractFallback")
  func contractHasNoUnmodelledFallback() throws {
    let swift = Set(ContractFallbackTable.rows.map(\.group))
    for d in try Self.doc()
    where !swift.contains(d.group) && !Self.nonMemberFallbacks.contains(d.group) && !Self.deferredGroups.contains(d.group) {
      Issue.record("CONTRACT.md group '\(d.group)' treats unknown as '\(d.fallback)' but no Swift type conforms to ContractFallback")
    }
  }

  @Test("Every deferred group still exists in CONTRACT.md")
  func deferredGroupsAreLive() throws {
    let groups = Set(try Self.doc().map(\.group))
    for g in Self.deferredGroups.subtracting(groups) {
      Issue.record("deferred group '\(g)' is no longer a \"treat as\" group in CONTRACT.md: remove it from deferredGroups")
    }
  }

  @Test("The table lists every ContractFallback conformance in the wire models", .tags(.sourceScan))
  func tableIsComplete() throws {
    let files = ["Packages/PulseKit/Sources/PulseKit/Models/Enums.swift",
                 "Packages/PulseKit/Sources/PulseKit/Push/PushModels.swift",
                 "Packages/PulseKit/Sources/PulseKit/Models/Session.swift",
                 "Packages/PulseKit/Sources/PulseKit/Mutations/MutationRefusalReason.swift",
                 "Packages/PulseKit/Sources/PulseKit/LiveActivity/AlertActivityState.swift"]
    var count = 0
    for file in files { count += try SourceTree.read(file).matches(of: /:\s*String,\s*ContractFallback/).count }
    #expect(count == ContractFallbackTable.rows.count)
  }

  /// Groups whose "treat as" text names a behaviour rather than a member; empty unless CONTRACT.md has one.
  static let nonMemberFallbacks: Set<String> = []

  /// "Treat as" groups this client deliberately does not model. Empty: every such group has a conformance.
  /// (`alert-activity-event` is not a "treat as" group: its unknown rule is a behaviour that ActivityKit applies, and
  /// `UnknownEnumProbe` covers it with a test-side type.)
  static let deferredGroups: Set<String> = []
}
