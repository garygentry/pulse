import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// Stable id for a declared-versus-scraped row: its fields plus an occurrence counter for exact duplicates.
struct DeclaredRowID: Hashable, Sendable {
  let state: String, drilldownId: String, scrapeTarget: String, job: String
  /// 0 for the first row with these fields, 1 for the next exact duplicate, and so on.
  let occurrence: Int

  /// Ids for `rows` in order; O(n) with one dictionary.
  static func ids(for rows: [DeclaredScrapeComparison]) -> [DeclaredRowID] {
    var seen: [Fields: Int] = [:]
    seen.reserveCapacity(rows.count)
    return rows.map { row in
      let fields = Fields(state: row.state.rawValue, drilldownId: row.drilldownId,
                          scrapeTarget: row.scrapeTarget ?? "", job: row.job ?? "")
      let occurrence = seen[fields, default: 0]
      seen[fields] = occurrence + 1
      return DeclaredRowID(state: fields.state, drilldownId: fields.drilldownId, scrapeTarget: fields.scrapeTarget,
                           job: fields.job, occurrence: occurrence)
    }
  }

  /// A string form, used as the scroll anchor.
  var anchor: String { "declared|\(state)|\(drilldownId)|\(scrapeTarget)|\(job)|\(occurrence)" }

  private struct Fields: Hashable {
    let state: String, drilldownId: String, scrapeTarget: String, job: String
  }
}

/// Everything the Coverage tab renders, derived once per estate value off the main actor.
struct CoverageDerived: Sendable, Equatable {
  let model: CoverageModelValue
  /// The outcome groups in display order: missing, unexpected, matched, engine, unknown.
  let groups: [DeclaredGroup]
  /// The total comparison count before grouping.
  let comparisonCount: Int

  struct DeclaredGroup: Sendable, Equatable, Identifiable {
    var id: DiffOutcome { outcome }
    let outcome: DiffOutcome
    let rows: [ComparisonRow]
    let ids: [DeclaredRowID]
    /// The flat index of the group's first row, for index-based identifiers.
    let offset: Int
  }

  /// Display order of the comparison groups.
  static let outcomeOrder: [DiffOutcome] = [.missing, .unexpected, .matched, .engine, .unknown]

  static func make(_ payload: EstatePayload) -> CoverageDerived {
    let model = CoverageModel.make(payload)
    var groups: [DeclaredGroup] = []
    var offset = 0
    for outcome in outcomeOrder {
      guard let rows = model.comparisons?[outcome], !rows.isEmpty else { continue }
      groups.append(DeclaredGroup(outcome: outcome, rows: rows, ids: DeclaredRowID.ids(for: rows.map(\.comparison)),
                                  offset: offset))
      offset += rows.count
    }
    return CoverageDerived(model: model, groups: groups,
                           comparisonCount: payload.declaredVersusScraped.value?.count ?? 0)
  }

  /// Nothing is missing or unexpected and the comparison is current.
  var agrees: Bool {
    model.comparisons != nil && model.comparisonPart.isCurrent
      && model.comparisonCounts[.missing, default: 0] == 0 && model.comparisonCounts[.unexpected, default: 0] == 0
  }

  /// The coverage block's state: an empty current coverage value is "No coverage rows"; a non-current part with no
  /// rows shows only its marker.
  var coverageState: ContentState {
    let total = model.buckets?.reduce(0) { $0 + $1.entries.count } ?? 0
    return ContentState.decide(hasValue: model.buckets != nil, totalCount: total, visibleCount: total,
                               activeFilterCount: 0, part: model.coveragePart, reason: .noCoverageRows)
  }
}

/// Coverage: the coverage part, class totals, the covered / gaps / suppressed buckets, then declared versus scraped.
/// Rows are read-only.
struct CoverageTab: View {
  let session: MonitoringSession
  let payload: EstatePayload
  @Binding var anchor: String?
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  /// Gaps open by default.
  @State private var expandedBuckets: Set<CoverageBucket> = [.gaps]
  @State private var derivation = HeldDerivation<EstatePayload, CoverageDerived>()

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 8, pinnedViews: [.sectionHeaders]) {
        if let derived = derivation.value {
          content(derived)
        } else {
          StateView.loading
        }
      }
      .scrollTargetLayout()
      .padding(.horizontal)
    }
    .scrollPosition(id: $anchor)
    .refreshable { await session.estate.refresh() }
    .task(id: payload) {
      let key = payload
      await derivation.derive(key, current: { [session] in session.estate.value }) { input in
        await Task.detached(priority: .userInitiated) { CoverageDerived.make(input) }.value
      }
    }
  }

  @ViewBuilder
  private func content(_ derived: CoverageDerived) -> some View {
    let model = derived.model
    PartMarker(state: model.coveragePart, source: MonitoringStrings.sourceCoverage, clock: session.clock,
               identifier: "estate.coverage.partMarker")
    if case .empty(let reason) = derived.coverageState {
      EmptyListView(kind: .empty(reason), onClearFilters: nil, identifier: "estate.coverage.empty")
    } else {
      if let totals = model.classTotals, !totals.isEmpty { classTotals(totals) }
      if let buckets = model.buckets {
        ForEach(buckets) { bucket in bucketGroup(bucket) }
      }
    }
    declared(derived)
  }

  // MARK: Class totals

  private func classTotals(_ totals: [ClassTotal]) -> some View {
    VStack(alignment: .leading, spacing: 6) {
      Text(MonitoringStrings.coverageClassTotals).font(.headline).accessibilityAddTraits(.isHeader)
      if !dynamicTypeSize.isAccessibilitySize {
        ClassTotalColumns(title: Text(MonitoringStrings.fieldClass),
                          cells: [Text(MonitoringStrings.coverageBucket(.covered)),
                                  Text(MonitoringStrings.coverageBucket(.gaps)),
                                  Text(MonitoringStrings.coverageBucket(.suppressed)), Text(MonitoringStrings.coverageTotal)])
          .font(.subheadline.weight(.semibold))
          .foregroundStyle(Tone.supportingText)
          // The column titles are shown, so they are one element (each row also speaks its own titles).
          .accessibilityElement(children: .combine)
      }
      ForEach(Array(totals.enumerated()), id: \.element.id) { index, total in
        ClassTotalRow(total: total, stacked: dynamicTypeSize.isAccessibilitySize)
          .accessibilityIdentifier("estate.coverage.classTotal.\(index)")
      }
    }
    .padding(.vertical, 8)
  }

  // MARK: Buckets

  private func bucketGroup(_ bucket: CoverageBucketView) -> some View {
    DisclosureGroup(isExpanded: bucketBinding(bucket.bucket)) {
      VStack(alignment: .leading, spacing: 8) {
        ForEach(Array(bucket.entries.enumerated()), id: \.element.rowID) { index, entry in
          CoverageEntryRow(entry: entry, showsRationale: bucket.bucket == .suppressed)
            .accessibilityIdentifier("estate.coverage.bucketRow.\(bucket.bucket.rawValue).\(index)")
        }
      }
      .padding(.top, 4)
    } label: {
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        Text(MonitoringStrings.coverageBucketTitle(String(localized: MonitoringStrings.coverageBucket(bucket.bucket)),
                                                   bucket.entries.count))
          .font(.headline)
        StatusLabel(StatusTables.targetStatus(.known(bucket.status)))
      }
    }
    .accessibilityIdentifier("estate.coverage.bucket.\(bucket.bucket.rawValue)")
  }

  private func bucketBinding(_ bucket: CoverageBucket) -> Binding<Bool> {
    Binding(get: { expandedBuckets.contains(bucket) },
            set: { open in if open { expandedBuckets.insert(bucket) } else { expandedBuckets.remove(bucket) } })
  }

  // MARK: Declared vs scraped

  @ViewBuilder
  private func declared(_ derived: CoverageDerived) -> some View {
    Text(MonitoringStrings.coverageDeclaredVsScraped).font(.headline).accessibilityAddTraits(.isHeader)
      .padding(.top, 12)
    PartMarker(state: derived.model.comparisonPart, source: MonitoringStrings.sourceDeclaredVsScraped,
               clock: session.clock, identifier: "estate.coverage.declared.partMarker")
    if derived.agrees {
      VStack(alignment: .leading, spacing: 2) {
        Text(MonitoringStrings.coverageAgree).font(.body.weight(.semibold))
        Text(MonitoringStrings.coverageAgreeDetail).font(.subheadline).foregroundStyle(Tone.supportingText)
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("estate.coverage.declared.agree")
    }
    ForEach(derived.groups) { group in
      Section {
        ForEach(Array(zip(group.ids, group.rows).enumerated()), id: \.element.0.anchor) { index, pair in
          ComparisonRowView(row: pair.1)
            .accessibilityIdentifier("estate.coverage.declared.\(group.offset + index)")
        }
      } header: {
        Text(MonitoringStrings.coverageOutcome(group.outcome))
          .font(.subheadline.weight(.semibold))
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.vertical, 4)
          .background(.bar)
          .accessibilityAddTraits(.isHeader)
      }
    }
    IncompleteMarker(count: derived.comparisonCount, cap: ContractLimits.declaredVersusScraped,
                     identifier: "estate.coverage.declared.incomplete")
  }
}

extension CoverageEntry {
  /// `"<kind>:<name>"`, the row id within a bucket.
  var rowID: String { "\(kind.rawValue):\(name)" }
}

/// The class name on its own line, then four equal number columns, so a long class name never squeezes the
/// numbers (or the numbers the name) on a narrow screen.
private struct ClassTotalColumns: View {
  let title: Text
  let cells: [Text]

  var body: some View {
    VStack(alignment: .leading, spacing: 2) {
      title.fixedSize(horizontal: false, vertical: true)
      HStack(alignment: .firstTextBaseline, spacing: 8) {
        ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
          cell.monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
        }
      }
    }
  }
}

/// One class totals row: a column row at default sizes, stacked label/value rows at accessibility sizes.
private struct ClassTotalRow: View {
  let total: ClassTotal
  let stacked: Bool

  private var sum: Int { total.covered + total.gaps + total.suppressed }
  private var name: String { String(localized: MonitoringStrings.collectionClass(total.collectionClass)) }

  var body: some View {
    Group {
      if stacked {
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: name).font(.body.weight(.semibold))
          KeyValueRow(label: Text(MonitoringStrings.coverageBucket(.covered)), value: "\(total.covered)",
                      identifier: "estate.coverage.classTotal.covered")
          KeyValueRow(label: Text(MonitoringStrings.coverageBucket(.gaps)), value: "\(total.gaps)",
                      identifier: "estate.coverage.classTotal.gaps")
          KeyValueRow(label: Text(MonitoringStrings.coverageBucket(.suppressed)), value: "\(total.suppressed)",
                      identifier: "estate.coverage.classTotal.suppressed")
          KeyValueRow(label: Text(MonitoringStrings.coverageTotal), value: "\(sum)",
                      identifier: "estate.coverage.classTotal.total")
        }
      } else {
        ClassTotalColumns(title: Text(verbatim: name).font(.body.weight(.semibold)),
                          cells: [Text(verbatim: "\(total.covered)"), Text(verbatim: "\(total.gaps)"),
                                  Text(verbatim: "\(total.suppressed)"), Text(verbatim: "\(sum)")])
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(MonitoringStrings.coverageClassTotalA11y(name, total.covered, total.gaps,
                                                                      total.suppressed, sum)))
  }
}

/// One coverage bucket row: name, kind, class, artifacts and, in the suppressed bucket, the rationale.
private struct CoverageEntryRow: View {
  let entry: CoverageEntry
  let showsRationale: Bool

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(verbatim: entry.name).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
      KeyValueRow(label: Text(MonitoringStrings.fieldKind), value: entry.kind.rawValue,
                  identifier: "estate.coverage.entry.kind")
      KeyValueRow(label: Text(MonitoringStrings.fieldClass),
                  value: String(localized: MonitoringStrings.collectionClass(entry.collectionClass)),
                  identifier: "estate.coverage.entry.class")
      if !entry.artifacts.isEmpty {
        KeyValueRow(label: Text(MonitoringStrings.fieldArtifacts), value: entry.artifacts.joined(separator: ", "),
                    monospaced: true, identifier: "estate.coverage.entry.artifacts")
      }
      if showsRationale {
        KeyValueRow(label: Text(MonitoringStrings.fieldRationale), value: CoverageModel.rationaleText(entry),
                    identifier: "estate.coverage.entry.rationale")
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
}

/// One declared-versus-scraped row: its status, entity, scrape target, job, scrape health and the full message.
private struct ComparisonRowView: View {
  let row: ComparisonRow

  private var comparison: DeclaredScrapeComparison { row.comparison }

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      StatusLabel(StatusTables.targetStatus(.known(row.status)))
      KeyValueRow(label: Text(MonitoringStrings.fieldEntity), value: comparison.drilldownId, monospaced: true,
                  identifier: "estate.coverage.declared.entity")
      if let target = comparison.scrapeTarget {
        KeyValueRow(label: Text(MonitoringStrings.fieldScrapeTarget), value: target, monospaced: true,
                    identifier: "estate.coverage.declared.scrapeTarget")
      }
      if let job = comparison.job {
        KeyValueRow(label: Text(MonitoringStrings.fieldJob), value: job, identifier: "estate.coverage.declared.job")
      }
      if let health = comparison.health {
        KeyValueRowView(label: Text(MonitoringStrings.fieldScrapeHealth),
                        identifier: "estate.coverage.declared.scrapeHealth") {
          StatusLabel(StatusTables.targetStatus(.known(StatusTables.scrapeHealth(health))))
        }
      }
      Text(verbatim: row.message)
        .font(.footnote)
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 4)
    .accessibilityElement(children: .combine)
  }
}
