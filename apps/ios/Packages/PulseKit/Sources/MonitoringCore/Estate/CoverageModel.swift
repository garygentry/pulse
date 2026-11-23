import Foundation
import PulseKit

/// The three disjoint coverage collections.
public enum CoverageBucket: String, Sendable, CaseIterable { case covered, gaps, suppressed }

/// Class totals (web `aggregateClassTotals`), one per collection class, sorted by the raw class name.
public struct ClassTotal: Sendable, Equatable, Identifiable {
  /// The raw collection class.
  public var id: String { collectionClass.rawValue }
  /// The collection class (an unknown class keeps its raw value and its own row).
  public let collectionClass: OpenEnum<CollectionClass>
  /// Per-bucket counts.
  public let covered: Int, gaps: Int, suppressed: Int

  init(collectionClass: OpenEnum<CollectionClass>, covered: Int, gaps: Int, suppressed: Int) {
    self.collectionClass = collectionClass
    self.covered = covered
    self.gaps = gaps
    self.suppressed = suppressed
  }
}

/// One coverage bucket with its rows.
public struct CoverageBucketView: Sendable, Equatable, Identifiable {
  public var id: CoverageBucket { bucket }
  public let bucket: CoverageBucket
  public let entries: [CoverageEntry]
  /// The bucket's base status (covered → ok, gaps → warning, suppressed → suppressed) through the estate
  /// effective-status rule.
  public let status: TargetStatus
}

/// Declared-versus-scraped outcome groups. An unknown state is `unknown`, never matched.
public enum DiffOutcome: String, Sendable, CaseIterable { case matched, missing, unexpected, engine, unknown }

/// One declared-versus-scraped row with its message.
public struct ComparisonRow: Sendable, Equatable, Identifiable {
  /// `"<drilldownId>|<job ?? "">|<scrapeTarget ?? "">|<index>"`, where index is the wire position.
  public let id: String
  public let comparison: DeclaredScrapeComparison
  public let outcome: DiffOutcome
  /// The outcome's base status through the estate effective-status rule.
  public let status: TargetStatus
  /// `comparison.message`, shown as received.
  public var message: String { comparison.message }
}

/// What the Coverage tab renders.
public struct CoverageModelValue: Sendable, Equatable {
  /// Coverage part. No value ⇒ `.unavailable` with the contract message; never zero rows shown as healthy.
  public let coveragePart: PartState
  /// `nil` when coverage has no value.
  public let classTotals: [ClassTotal]?
  /// Covered, gaps, suppressed in that order; `nil` when coverage has no value.
  public let buckets: [CoverageBucketView]?
  public let comparisonPart: PartState
  /// Grouped by outcome, server order within each; every outcome has an entry. `nil` when absent.
  public let comparisons: [DiffOutcome: [ComparisonRow]]?
  /// Counts per outcome (every outcome present; all zero when absent).
  public let comparisonCounts: [DiffOutcome: Int]
  /// The comparison list reached the contract cap.
  public let comparisonsMayBeIncomplete: Bool
}

/// The Coverage tab model.
public enum CoverageModel {
  /// Shown for a suppressed entry with no suppression record.
  static let noRationale = "— (no rationale recorded)"

  public static func make(_ payload: EstatePayload) -> CoverageModelValue {
    let coverage = payload.coverage
    let coveragePart = part(coverage.availability, hasValue: coverage.value != nil)
    var classTotals: [ClassTotal]?
    var buckets: [CoverageBucketView]?
    if let report = coverage.value {
      let stale = isStale(coverage.availability)
      classTotals = Self.classTotals(report)
      buckets = CoverageBucket.allCases.map { bucket in
        CoverageBucketView(bucket: bucket, entries: entries(report, bucket),
                           status: EffectiveStatus.estate(base: baseStatus(bucket), stale: stale))
      }
    }

    let section = payload.declaredVersusScraped
    let comparisonPart = part(section.availability, hasValue: section.value != nil)
    var counts: [DiffOutcome: Int] = [:]
    for outcome in DiffOutcome.allCases { counts[outcome] = 0 }
    var comparisons: [DiffOutcome: [ComparisonRow]]?
    var mayBeIncomplete = false
    if let list = section.value {
      let stale = isStale(section.availability)
      var grouped: [DiffOutcome: [ComparisonRow]] = [:]
      for outcome in DiffOutcome.allCases { grouped[outcome] = [] }
      for (index, comparison) in list.enumerated() {
        let outcome = Self.outcome(comparison.state)
        let base = CoreIndirections.declaredScrape[outcome.rawValue] ?? .unknown
        let id = "\(comparison.drilldownId)|\(comparison.job ?? "")|\(comparison.scrapeTarget ?? "")|\(index)"
        grouped[outcome, default: []].append(
          ComparisonRow(id: id, comparison: comparison, outcome: outcome,
                        status: EffectiveStatus.estate(base: base, stale: stale)))
        counts[outcome, default: 0] += 1
      }
      comparisons = grouped
      mayBeIncomplete = ListCompleteness.mayBeIncomplete(count: list.count, cap: ContractLimits.declaredVersusScraped)
    }
    return CoverageModelValue(coveragePart: coveragePart, classTotals: classTotals, buckets: buckets,
                              comparisonPart: comparisonPart, comparisons: comparisons,
                              comparisonCounts: counts, comparisonsMayBeIncomplete: mayBeIncomplete)
  }

  /// `"<class>: <rationale>"`; no suppression → "— (no rationale recorded)"; empty class → "unclassified";
  /// blank rationale → "no rationale recorded".
  public static func rationaleText(_ entry: CoverageEntry) -> String {
    guard let suppression = entry.suppressed else { return noRationale }
    let raw = suppression.class.rawValue
    let cls = raw.isEmpty ? "unclassified" : raw
    let rationale = suppression.rationale
    let why = rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "no rationale recorded" : rationale
    return "\(cls): \(why)"
  }

  /// Covered, gaps and suppressed counts per collection class, sorted by raw class with `TextOrdering`.
  public static func classTotals(_ report: CoverageReport) -> [ClassTotal] {
    var order: [String] = []
    var classes: [String: OpenEnum<CollectionClass>] = [:]
    var counts: [String: [Int]] = [:]
    for (slot, bucket) in CoverageBucket.allCases.enumerated() {
      for entry in entries(report, bucket) {
        let key = entry.collectionClass.rawValue
        if counts[key] == nil {
          order.append(key)
          classes[key] = entry.collectionClass
          counts[key] = [0, 0, 0]
        }
        counts[key]?[slot] += 1
      }
    }
    return order
      .sorted { TextOrdering.areInIncreasingOrder($0, $1) }
      .compactMap { key in
        guard let cls = classes[key], let c = counts[key] else { return nil }
        return ClassTotal(collectionClass: cls, covered: c[0], gaps: c[1], suppressed: c[2])
      }
  }

  // MARK: Internal

  /// The outcome for a wire state; an unknown state is `.unknown`.
  static func outcome(_ state: OpenEnum<DeclaredScrapeState>) -> DiffOutcome {
    guard let known = state.known else { return .unknown }
    return DiffOutcome(rawValue: known.rawValue) ?? .unknown
  }

  static func baseStatus(_ bucket: CoverageBucket) -> TargetStatus {
    let key: CoverageClassification = switch bucket {
    case .covered: .covered
    case .gaps: .gap
    case .suppressed: .suppressed
    }
    return key.baseStatus
  }

  static func entries(_ report: CoverageReport, _ bucket: CoverageBucket) -> [CoverageEntry] {
    switch bucket {
    case .covered: report.covered
    case .gaps: report.gaps
    case .suppressed: report.suppressed
    }
  }

  /// A section with a value is stale whenever its availability is not current (an unknown state included).
  static func isStale(_ availability: DataAvailability) -> Bool {
    availability.state.known != .current
  }

  /// The section's part; a section with no value is always unavailable with the contract message.
  static func part(_ availability: DataAvailability, hasValue: Bool) -> PartState {
    hasValue ? PartState(availability)
      : .unavailable(lastGoodAt: availability.lastGoodAt?.date, message: availability.message)
  }
}
