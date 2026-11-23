import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("CoverageModel")
struct CoverageModelTests {
  private static func availability(_ state: String, message: Any = NSNull()) -> [String: Any] {
    ["lastGoodAt": "2026-01-01T00:00:00.000Z", "message": message, "source": "rendered-estate", "state": state]
  }

  private static func entry(_ cls: String, _ name: String, suppressed: Any = NSNull()) -> [String: Any] {
    ["artifacts": [String](), "collectionClass": cls, "kind": "host", "name": name, "suppressed": suppressed]
  }

  private static func comparisons(_ list: [[String: Any]], state: String = "current") -> [String: Any] {
    ["availability": availability(state), "value": list]
  }

  private static func comparison(_ state: String, id: String = "host:a", job: Any = NSNull(),
                                 target: Any = NSNull()) -> [String: Any] {
    ["drilldownId": id, "job": job, "message": "m-\(state)", "scrapeTarget": target, "state": state]
  }

  private static func coverage(state: String = "current", covered: [[String: Any]] = [],
                               gaps: [[String: Any]] = [], suppressed: [[String: Any]] = []) -> [String: Any] {
    ["availability": availability(state),
     "value": ["bundleId": "sha256:0", "formatVersion": 2, "covered": covered, "gaps": gaps,
               "suppressed": suppressed] as [String: Any]]
  }

  @Test("No coverage value gives an unavailable part with the contract message and no totals or buckets")
  func absentValue() throws {
    let payload = try EstateBuilders.edited {
      $0["coverage"] = ["availability": Self.availability("current", message: "Renderer not run."), "value": NSNull()]
    }
    let model = CoverageModel.make(payload)
    #expect(model.coveragePart == .unavailable(lastGoodAt: try #require(ISO8601DateFormatter().date(
      from: "2026-01-01T00:00:00Z")), message: "Renderer not run."))
    #expect(model.classTotals == nil)
    #expect(model.buckets == nil)
  }

  @Test("Typical: buckets in order covered, gaps, suppressed with their base statuses")
  func typicalBuckets() throws {
    let model = CoverageModel.make(try EstateBuilders.fixture("typical"))
    let buckets = try #require(model.buckets)
    #expect(buckets.map(\.bucket) == [.covered, .gaps, .suppressed])
    #expect(buckets.map(\.status) == [.ok, .warning, .suppressed])
    #expect(model.coveragePart == .current)
  }

  @Test("Stale coverage downgrades only the covered bucket's ok status")
  func staleBuckets() throws {
    let payload = try EstateBuilders.edited { $0["coverage"] = Self.coverage(state: "stale") }
    let buckets = try #require(CoverageModel.make(payload).buckets)
    #expect(buckets.map(\.status) == [.unknown, .warning, .suppressed])
  }

  @Test("Class totals sort by raw class with TextOrdering; an unknown class keeps its own row")
  func classTotalsOrder() throws {
    let payload = try EstateBuilders.edited {
      $0["coverage"] = Self.coverage(
        covered: [Self.entry("probe-only", "a"), Self.entry("future-value", "b"), Self.entry("excluded", "c")],
        gaps: [Self.entry("future-value", "d")],
        suppressed: [Self.entry("Managed-linux", "e")])
    }
    let totals = try #require(CoverageModel.make(payload).classTotals)
    #expect(totals.map(\.id) == ["excluded", "future-value", "Managed-linux", "probe-only"])
    let unknown = try #require(totals.first { $0.id == "future-value" })
    #expect(unknown.collectionClass.known == nil)
    #expect(unknown.covered == 1)
    #expect(unknown.gaps == 1)
    #expect(unknown.suppressed == 0)
  }

  @Test("Comparisons group by outcome in DiffOutcome order, server order within; unknown is never matched")
  func comparisonGrouping() throws {
    let payload = try EstateBuilders.edited {
      $0["declaredVersusScraped"] = Self.comparisons([
        Self.comparison("missing", id: "host:m1"), Self.comparison("future-state", id: "host:x"),
        Self.comparison("matched", id: "host:a", job: "j", target: "t"), Self.comparison("missing", id: "host:m2"),
        Self.comparison("engine", id: ""),
      ])
    }
    let model = CoverageModel.make(payload)
    let groups = try #require(model.comparisons)
    #expect(groups[.missing]?.map(\.comparison.drilldownId) == ["host:m1", "host:m2"])
    #expect(groups[.matched]?.first?.id == "host:a|j|t|2")
    #expect(groups[.missing]?.first?.id == "host:m1|||0")
    let unknown = try #require(groups[.unknown]?.first)
    #expect(unknown.outcome == .unknown)
    #expect(unknown.status == .unknown)
    #expect(unknown.message == "m-future-state")
    #expect(groups[.matched]?.first?.status == .ok)
    #expect(groups[.engine]?.first?.status == .ok)
    #expect(groups[.missing]?.first?.status == .warning)
    #expect(model.comparisonCounts == [.matched: 1, .missing: 2, .unexpected: 0, .engine: 1, .unknown: 1])
  }

  @Test("Stale comparisons downgrade matched to unknown")
  func staleComparisons() throws {
    let payload = try EstateBuilders.edited {
      $0["declaredVersusScraped"] = Self.comparisons([Self.comparison("matched")], state: "stale")
    }
    let groups = try #require(CoverageModel.make(payload).comparisons)
    #expect(groups[.matched]?.first?.status == .unknown)
  }

  @Test("Comparisons may be incomplete at exactly 4096 rows", arguments: [(4095, false), (4096, true)])
  func comparisonCap(count: Int, incomplete: Bool) throws {
    let list = (0..<count).map { Self.comparison("matched", id: "host:\($0)") }
    let payload = try EstateBuilders.edited { $0["declaredVersusScraped"] = Self.comparisons(list) }
    let model = CoverageModel.make(payload)
    #expect(model.comparisonsMayBeIncomplete == incomplete)
  }

  @Test("Absent comparisons: nil groups, zero counts, unavailable part")
  func absentComparisons() throws {
    let payload = try EstateBuilders.edited {
      $0["declaredVersusScraped"] = ["availability": Self.availability("unavailable"), "value": NSNull()]
    }
    let model = CoverageModel.make(payload)
    #expect(model.comparisons == nil)
    #expect(model.comparisonCounts.values.allSatisfy { $0 == 0 })
    #expect(!model.comparisonsMayBeIncomplete)
    if case .unavailable = model.comparisonPart {} else { Issue.record("expected unavailable") }
  }

  @Test("rationaleText rules")
  func rationaleText() {
    func entry(_ suppressed: EstateSuppression?) -> CoverageEntry {
      CoverageEntry(artifacts: [], collectionClass: .known(.managedLinux), kind: .known(.host), name: "h",
                    suppressed: suppressed)
    }
    #expect(CoverageModel.rationaleText(entry(nil)) == "— (no rationale recorded)")
    #expect(CoverageModel.rationaleText(entry(.init(class: .known(.excluded), rationale: "Gone")))
      == "excluded: Gone")
    #expect(CoverageModel.rationaleText(entry(.init(class: OpenEnum(rawValue: ""), rationale: "Why")))
      == "unclassified: Why")
    #expect(CoverageModel.rationaleText(entry(.init(class: .known(.knownExpected), rationale: "  \n")))
      == "known-expected: no rationale recorded")
    #expect(CoverageModel.rationaleText(entry(.init(class: OpenEnum(rawValue: "future"), rationale: "")))
      == "future: no rationale recorded")
  }

  @Test("Present-but-empty coverage: current is the clean empty state, stale is content with the marker")
  func emptyContentState() throws {
    for (state, expectEmpty) in [("current", true), ("stale", false)] {
      let payload = try EstateBuilders.edited { $0["coverage"] = Self.coverage(state: state) }
      let model = CoverageModel.make(payload)
      let total = (model.buckets ?? []).reduce(0) { $0 + $1.entries.count }
      let decided = ContentState.decide(hasValue: model.classTotals != nil, totalCount: total, visibleCount: total,
                                        activeFilterCount: 0, part: model.coveragePart, reason: .noCoverageRows)
      #expect(decided == (expectEmpty ? .empty(.noCoverageRows) : .content), "\(state)")
      #expect(model.coveragePart.isCurrent == expectEmpty)
    }
  }
}
