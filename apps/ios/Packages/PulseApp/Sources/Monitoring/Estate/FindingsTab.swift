import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// What the Findings derivation is computed from: the estate value and the filter.
struct FindingsKey: Equatable, Sendable {
  let payload: EstatePayload
  let filter: FindingsFilter
}

/// Everything the Findings tab renders, derived once per (estate value, filter) off the main actor.
struct FindingsDerived: Sendable, Equatable {
  let model: FindingsModelValue
  /// One stable string id per row: the finding id plus an occurrence counter for exact duplicates.
  let rowIDs: [String]

  static func make(_ key: FindingsKey) -> FindingsDerived {
    let model = FindingsModel.make(key.payload, filter: key.filter)
    return FindingsDerived(model: model, rowIDs: rowIDs(model.rows ?? []))
  }

  /// `"<code>|<file>|<path>|<occurrence>"` for each finding, in order.
  static func rowIDs(_ findings: [Finding]) -> [String] {
    var seen: [FindingID: Int] = [:]
    return findings.map { finding in
      let id = FindingsModel.id(finding)
      let occurrence = seen[id, default: 0]
      seen[id] = occurrence + 1
      return "\(id.code)|\(id.file)|\(id.path)|\(occurrence)"
    }
  }

  /// What the list shows.
  enum Display: Equatable {
    /// No findings value: the part marker is the whole content.
    case markerOnly
    case state(ContentState)
    /// A non-current part whose retained value is empty.
    case lastRenderEmpty
  }

  /// What the list shows under `activeFilterCount` active filters.
  func display(activeFilterCount: Int) -> Display {
    guard let rows = model.rows else { return .markerOnly }
    if model.totalCount == 0, !model.part.isCurrent { return .lastRenderEmpty }
    return .state(ContentState.decide(hasValue: true, totalCount: model.totalCount, visibleCount: rows.count,
                                      activeFilterCount: activeFilterCount, part: model.part, reason: .noFindings))
  }
}

/// Findings: the filter button and Clear, the findings part, then the findings most severe first. Rows are
/// read-only.
struct FindingsTab: View {
  @Bindable var session: MonitoringSession
  let payload: EstatePayload
  @Binding var anchor: String?
  @State private var showingFilter = false
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  @State private var derivation = HeldDerivation<FindingsKey, FindingsDerived>()

  private var key: FindingsKey { FindingsKey(payload: payload, filter: session.findingsFilter) }

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 8) {
        filterBar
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
    .sheet(isPresented: $showingFilter) {
      FindingsFilterSheet(filter: $session.findingsFilter, codes: derivation.value?.model.codes ?? [])
        .closesForAppRoutes()
    }
    .task(id: key) {
      let key = self.key
      await derivation.derive(key, current: { [session] in
        session.estate.value.map { FindingsKey(payload: $0, filter: session.findingsFilter) }
      }) { input in
        await Task.detached(priority: .userInitiated) { FindingsDerived.make(input) }.value
      }
    }
  }

  private var filterBar: some View {
    AdaptiveStack(verticalAlignment: .center, spacing: 12) {
      Button { showingFilter = true } label: {
        Label {
          Text(MonitoringStrings.findingsFilter(session.findingsFilter.activeCount))
            .fixedSize(horizontal: false, vertical: true)
        } icon: {
          Image(systemName: "line.3.horizontal.decrease.circle")
        }
      }
      .buttonStyle(.bordered)
      // At accessibility sizes the title alone fills the width; the icon would push it to clipping.
      .labelStyle(FilterLabelStyle(titleOnly: dynamicTypeSize.isAccessibilitySize))
      .accessibilityIdentifier("estate.findings.filter")
      if session.findingsFilter.activeCount > 0 {
        Button { session.findingsFilter = .none } label: { Text(MonitoringStrings.findingsClear) }
          .buttonStyle(.borderless)
          .accessibilityIdentifier("estate.findings.clear")
      }
    }
    .padding(.vertical, 4)
  }

  @ViewBuilder
  private func content(_ derived: FindingsDerived) -> some View {
    PartMarker(state: derived.model.part, source: MonitoringStrings.sourceFindings, clock: session.clock,
               identifier: "estate.findings.partMarker")
    switch derived.display(activeFilterCount: session.findingsFilter.activeCount) {
    case .markerOnly:
      EmptyView()
    case .lastRenderEmpty:
      Text(MonitoringStrings.findingsLastRenderEmpty)
        .foregroundStyle(Tone.supportingText)
        .accessibilityIdentifier("estate.findings.lastRenderEmpty")
    case .state(.empty(let reason)):
      EmptyListView(kind: .empty(reason), onClearFilters: nil, identifier: "estate.findings.empty")
    case .state(.filteredEmpty(let count)):
      EmptyListView(kind: .filteredEmpty(activeFilterCount: count), onClearFilters: { session.findingsFilter = .none },
                    identifier: "estate.findings.filteredEmpty",
                    filteredCopy: (MonitoringStrings.findingsFilteredEmpty,
                                   MonitoringStrings.findingsFilteredEmptyMessage))
    case .state:
      let rows = derived.model.rows ?? []
      ForEach(Array(zip(derived.rowIDs, rows).enumerated()), id: \.element.0) { index, pair in
        FindingRowView(finding: pair.1)
          .accessibilityIdentifier("estate.findings.row.\(index)")
      }
      IncompleteMarker(count: derived.model.totalCount, cap: ContractLimits.findings,
                       identifier: "estate.findings.incomplete")
    }
  }
}

/// One finding: severity, raw code, location, message and fix.
private struct FindingRowView: View {
  let finding: Finding

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        StatusLabel(StatusTables.targetStatus(.known(StatusTables.findingSeverity(finding.severity))))
        Text(verbatim: finding.code.rawValue).font(.subheadline.monospaced())
      }
      Text(verbatim: FindingsModel.location(finding))
        .font(.caption.monospaced())
        .foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
      Text(verbatim: finding.message).fixedSize(horizontal: false, vertical: true)
      if !finding.fix.isEmpty {
        Text(MonitoringStrings.findingsFix(finding.fix))
          .font(.footnote)
          .fixedSize(horizontal: false, vertical: true)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 6)
    .accessibilityElement(children: .combine)
  }
}

/// The Findings filter: a toggle per severity and per raw code (so unknown codes can be filtered). Toggles change
/// the session's filter directly.
private struct FindingsFilterSheet: View {
  @Binding var filter: FindingsFilter
  let codes: [String]
  @Environment(\.dismiss) private var dismiss

  var body: some View {
    NavigationStack {
      List {
        Section {
          ForEach(FindingSeverity.allCases, id: \.self) { severity in
            Toggle(isOn: severityBinding(severity)) { Text(MonitoringStrings.findingSeverity(severity)) }
              .accessibilityIdentifier("estate.findings.severity.\(severity.rawValue)")
          }
        } header: {
          Text(MonitoringStrings.findingsSeverity)
        }
        if !codes.isEmpty {
          Section {
            ForEach(Array(codes.enumerated()), id: \.element) { index, code in
              Toggle(isOn: codeBinding(code)) { Text(verbatim: code).font(.body.monospaced()) }
                .accessibilityIdentifier("estate.findings.code.\(index)")
            }
          } header: {
            Text(MonitoringStrings.findingsCode)
          }
        }
      }
      .navigationTitle(Text(MonitoringStrings.findingsSheetTitle))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .confirmationAction) {
          Button { dismiss() } label: { Text(MonitoringStrings.done) }
        }
      }
    }
    .presentationDetents([.medium, .large])
    .accessibilityIdentifier("estate.findings.sheet")
  }

  private func severityBinding(_ severity: FindingSeverity) -> Binding<Bool> {
    Binding(get: { filter.severities.contains(severity) },
            set: { on in if on { filter.severities.insert(severity) } else { filter.severities.remove(severity) } })
  }

  private func codeBinding(_ code: String) -> Binding<Bool> {
    Binding(get: { filter.codes.contains(code) },
            set: { on in if on { filter.codes.insert(code) } else { filter.codes.remove(code) } })
  }
}

/// The filter button's label: icon and title, or the title alone.
private struct FilterLabelStyle: LabelStyle {
  let titleOnly: Bool

  func makeBody(configuration: Configuration) -> some View {
    if titleOnly {
      configuration.title
    } else {
      HStack(spacing: 6) {
        configuration.icon
        configuration.title
      }
    }
  }
}
