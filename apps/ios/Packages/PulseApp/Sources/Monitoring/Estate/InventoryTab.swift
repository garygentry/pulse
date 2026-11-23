import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The read-only relationships lists under the host tree.
enum RelationshipList: String, CaseIterable, Sendable { case channels, routing, suppressions }

/// What the Inventory derivation is computed from: the estate value and the search text.
struct InventoryKey: Equatable, Sendable {
  let payload: EstatePayload
  let search: String
}

/// Everything the Inventory tab renders, derived once per (estate value, search) off the main actor.
struct InventoryDerived: Sendable, Equatable {
  let model: InventoryModel
  /// From the unfiltered declared model, so a search never hides a relationship row.
  let relationships: RelationshipRows
  /// The coverage section's non-current state while it still carries a value.
  let staleness: CoverageStaleness?
  /// The worst live-target availability, `.current` when every live row is current.
  let livePart: PartState
  /// The flat index of each group's first host, for index-based identifiers.
  let hostOffsets: [Int]

  static func make(_ key: InventoryKey) -> InventoryDerived {
    let model = InventoryTree.model(key.payload, search: key.search)
    var offsets: [Int] = []
    var next = 0
    for group in model.groups {
      offsets.append(next)
      next += group.hosts.count
    }
    return InventoryDerived(model: model, relationships: Relationships.rows(key.payload.estate),
                            staleness: InventoryTree.staleness(key.payload.coverage),
                            livePart: livePart(key.payload.liveTargets), hostOffsets: offsets)
  }

  /// The worst non-current live availability, ranked unavailable, stale, not configured; the first row of the worst
  /// rank wins. `.current` when every row is current (or there are none).
  static func livePart(_ targets: [EstateTargetState]) -> PartState {
    func rank(_ part: PartState) -> Int {
      switch part {
      case .unavailable: 3
      case .stale: 2
      case .notConfigured: 1
      case .current: 0
      }
    }
    var worst: PartState = .current
    for target in targets {
      let part = PartState(target.availability)
      if rank(part) > rank(worst) { worst = part }
    }
    return worst
  }
}

/// Inventory: search, host rows grouped by collection class with nested services, orphaned services, then the
/// relationships lists. Rows push target detail.
struct InventoryTab: View {
  @Bindable var session: MonitoringSession
  let payload: EstatePayload
  @Binding var anchor: String?
  @Environment(\.dynamicTypeSize) private var dynamicTypeSize
  /// Host drilldown ids the operator expanded; all collapsed by default.
  @State private var expanded: Set<String> = []
  /// Hosts the operator collapsed while a search was expanding them.
  @State private var collapsedInSearch: Set<String> = []
  @State private var relationships: RelationshipList = .channels
  @State private var derivation = HeldDerivation<InventoryKey, InventoryDerived>()

  private var key: InventoryKey { InventoryKey(payload: payload, search: session.estateSearch) }
  private var searchActive: Bool { !session.estateSearch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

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
    .searchable(text: $session.estateSearch, placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(dynamicTypeSize.isAccessibilitySize ? MonitoringStrings.inventorySearchPromptShort
                                                                  : MonitoringStrings.inventorySearchPrompt))
    .refreshable { await session.estate.refresh() }
    .task(id: key) {
      let key = self.key
      await derivation.derive(key, current: { [session] in
        session.estate.value.map { InventoryKey(payload: $0, search: session.estateSearch) }
      }) { input in
        await Task.detached(priority: .userInitiated) { InventoryDerived.make(input) }.value
      }
    }
  }

  @ViewBuilder
  private func content(_ derived: InventoryDerived) -> some View {
    let model = derived.model
    PartMarker(state: model.coveragePart, source: MonitoringStrings.sourceCoverage, clock: session.clock,
               identifier: "estate.inventory.partMarker.coverage")
    PartMarker(state: derived.livePart, source: MonitoringStrings.sourceLiveTargets, clock: session.clock,
               identifier: "estate.inventory.partMarker.live")
    switch Self.contentState(model, searchActive: searchActive) {
    case .empty(let reason):
      EmptyListView(kind: .empty(reason), onClearFilters: nil, identifier: "estate.inventory.empty")
    case .filteredEmpty(let count):
      EmptyListView(kind: .filteredEmpty(activeFilterCount: count), onClearFilters: { session.estateSearch = "" },
                    identifier: "estate.inventory.filteredEmpty",
                    filteredCopy: (MonitoringStrings.inventoryFilteredEmpty,
                                   MonitoringStrings.inventoryFilteredEmptyMessage),
                    clearButton: (MonitoringStrings.inventoryClearSearch, "estate.inventory.clearSearch"))
    case .loading, .content:
      hosts(derived)
      IncompleteMarker(count: payload.liveTargets.count, cap: ContractLimits.liveTargets,
                       identifier: "estate.inventory.incomplete")
    }
    if !Relationships.isHidden(search: session.estateSearch, treeIsEmpty: model.visibleHosts == 0) {
      relationshipsSection(derived.relationships)
    }
  }

  @ViewBuilder
  private func hosts(_ derived: InventoryDerived) -> some View {
    ForEach(Array(derived.model.groups.enumerated()), id: \.element.id) { groupIndex, group in
      Section {
        let offset = derived.hostOffsets[groupIndex]
        ForEach(Array(group.hosts.enumerated()), id: \.element.id) { hostIndex, row in
          let index = offset + hostIndex
          let open = isExpanded(row)
          InventoryHostRowView(row: row, staleness: derived.staleness, isExpanded: open, index: index) {
            toggle(row, wasOpen: open)
          }
          if open {
            ForEach(Array(row.services.enumerated()), id: \.element.id) { serviceIndex, service in
              InventoryServiceRowView(row: service, staleness: derived.staleness)
                .accessibilityIdentifier("estate.inventory.service.\(index).\(serviceIndex)")
            }
          }
        }
      } header: {
        ClassHeader(title: Text(MonitoringStrings.collectionClass(group.collectionClass)),
                    count: group.hosts.count)
          .accessibilityIdentifier("estate.inventory.classHeader.\(groupIndex)")
      }
    }
    if !derived.model.orphans.isEmpty {
      Section {
        ForEach(Array(derived.model.orphans.enumerated()), id: \.element.drilldownId) { index, service in
          OrphanedServiceRowView(service: service)
            .accessibilityIdentifier("estate.inventory.service.orphaned.\(index)")
        }
      } header: {
        ClassHeader(title: Text(MonitoringStrings.inventoryOrphaned), count: nil)
          .accessibilityIdentifier("estate.inventory.classHeader.orphaned")
      }
    }
  }

  private func relationshipsSection(_ rows: RelationshipRows) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Picker(selection: $relationships) {
        ForEach(RelationshipList.allCases, id: \.self) { list in
          Text(MonitoringStrings.relationshipsList(list)).tag(list)
        }
      } label: {
        Text(MonitoringStrings.relationshipsLabel)
      }
      .adaptivePickerStyle(accessibilitySize: dynamicTypeSize.isAccessibilitySize)
      .accessibilityIdentifier("estate.relationships.picker")
      RelationshipListView(list: relationships, rows: rows)
    }
    .padding(.top, 16)
  }

  private func isExpanded(_ row: InventoryHostRow) -> Bool {
    guard !row.services.isEmpty else { return false }
    return searchActive ? !collapsedInSearch.contains(row.id) : expanded.contains(row.id)
  }

  private func toggle(_ row: InventoryHostRow, wasOpen: Bool) {
    if searchActive {
      if wasOpen { collapsedInSearch.insert(row.id) } else { collapsedInSearch.remove(row.id) }
    } else {
      if wasOpen { expanded.remove(row.id) } else { expanded.insert(row.id) }
    }
  }

  /// The host list's state. The declared model has no availability of its own, so its part is current; an active
  /// search counts as one filter.
  static func contentState(_ model: InventoryModel, searchActive: Bool) -> ContentState {
    ContentState.decide(hasValue: true, totalCount: model.totalHosts + model.orphans.count,
                        visibleCount: model.visibleHosts + model.orphans.count,
                        activeFilterCount: searchActive ? 1 : 0, part: .current, reason: .noInventory)
  }
}

/// A pinned class-run header: the class label and, for host groups, "N hosts".
private struct ClassHeader: View {
  let title: Text
  let count: Int?

  var body: some View {
    AdaptiveStack(spacing: 8) {
      title.font(.headline)
      if let count {
        Text(MonitoringStrings.inventoryHostCount(count)).font(.subheadline).foregroundStyle(Tone.supportingText)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 6)
    .background(.bar)
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}

/// One Inventory host: a separate disclosure button for its services, then a link to target detail with the
/// coverage and live badges, class, service count, provenance and any suppression.
struct InventoryHostRowView: View {
  let row: InventoryHostRow
  let staleness: CoverageStaleness?
  let isExpanded: Bool
  let index: Int
  let toggle: () -> Void

  private var host: EstateHost { row.host }

  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: 8) {
      if !row.services.isEmpty {
        Button(action: toggle) {
          Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
            .frame(minWidth: 28, minHeight: 28)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text(isExpanded ? MonitoringStrings.inventoryHideServices
                                            : MonitoringStrings.inventoryShowServices))
        .accessibilityValue(Text(MonitoringStrings.inventoryServiceCount(row.services.count)))
        .accessibilityIdentifier("estate.inventory.host.\(index).disclosure")
      }
      DestinationRow(destination: .target(TargetKey(kind: .host, id: row.id))) {
        VStack(alignment: .leading, spacing: 4) {
          Text(verbatim: host.name).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
          AdaptiveStack(verticalAlignment: .center, spacing: 8) {
            Text(MonitoringStrings.collectionClass(host.collectionClass)).font(.subheadline)
            EstateCoverageBadge(status: row.status, coverage: row.coverage, staleness: staleness)
            EstateLiveBadge(live: row.live)
            Text(MonitoringStrings.inventoryServiceCount(row.services.count)).font(.subheadline)
              .foregroundStyle(Tone.supportingText)
          }
          ProvenanceText(provenance: host.provenance)
          if let suppression = host.suppressed { SuppressionLine(suppression: suppression) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
      }
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(row, staleness: staleness)))
      .accessibilityAddTraits(.isButton)
      .accessibilityActions {
        if !row.services.isEmpty {
          Button(action: toggle) {
            Text(isExpanded ? MonitoringStrings.inventoryHideServices : MonitoringStrings.inventoryShowServices)
          }
        }
      }
    }
    .padding(.vertical, 4)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("estate.inventory.host.\(index)")
  }

  /// "<name>, <coverage>, <live>, <class>, N services[, <suppression>]".
  static func accessibilityLabel(_ row: InventoryHostRow, staleness: CoverageStaleness?) -> String {
    var parts = [
      row.host.name,
      String(localized: EstateCoverageBadge.presentation(row.status, coverage: row.coverage, staleness: staleness).label),
      String(localized: EstateLiveBadge.presentation(row.live).label),
      String(localized: MonitoringStrings.collectionClass(row.host.collectionClass)),
      String(localized: MonitoringStrings.inventoryServiceCount(row.services.count)),
    ]
    if let suppression = row.host.suppressed {
      parts.append(String(localized: SuppressionLine.text(suppression)))
    }
    return parts.joined(separator: ", ")
  }
}

/// One service under its host: kind, coverage and live badges, provenance and any suppression.
struct InventoryServiceRowView: View {
  let row: InventoryServiceRow
  let staleness: CoverageStaleness?
  @ScaledMetric private var indent: CGFloat = 24

  private var service: EstateService { row.service }

  var body: some View {
    DestinationRow(destination: .target(TargetKey(kind: .service, id: row.id))) {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: service.name).font(.body).fixedSize(horizontal: false, vertical: true)
        AdaptiveStack(verticalAlignment: .center, spacing: 8) {
          KindBadge(kind: service.kind)
          EstateCoverageBadge(status: row.status, coverage: row.coverage, staleness: staleness)
          EstateLiveBadge(live: row.live)
        }
        ProvenanceText(provenance: service.provenance)
        if let suppression = service.suppressed { SuppressionLine(suppression: suppression) }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .padding(.leading, indent)
    .padding(.vertical, 2)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(row, staleness: staleness)))
    .accessibilityAddTraits(.isButton)
  }

  /// "<host>/<name>, <kind>, <coverage>, <live>[, <suppression>]".
  static func accessibilityLabel(_ row: InventoryServiceRow, staleness: CoverageStaleness?) -> String {
    var parts = [
      "\(row.service.host)/\(row.service.name)", row.service.kind,
      String(localized: EstateCoverageBadge.presentation(row.status, coverage: row.coverage, staleness: staleness).label),
      String(localized: EstateLiveBadge.presentation(row.live).label),
    ]
    if let suppression = row.service.suppressed {
      parts.append(String(localized: SuppressionLine.text(suppression)))
    }
    return parts.joined(separator: ", ")
  }
}

/// A service whose host is not declared: no coverage or live join, so name, kind, host and provenance only.
private struct OrphanedServiceRowView: View {
  let service: EstateService

  var body: some View {
    DestinationRow(destination: .target(TargetKey(kind: .service, id: service.drilldownId))) {
      VStack(alignment: .leading, spacing: 4) {
        Text(verbatim: "\(service.host)/\(service.name)").font(.body).fixedSize(horizontal: false, vertical: true)
        KindBadge(kind: service.kind)
        ProvenanceText(provenance: service.provenance)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .contentShape(Rectangle())
    }
    .padding(.vertical, 2)
    .accessibilityElement(children: .combine)
  }
}

/// The coverage badge: the coverage status's tone and symbol with the coverage label ("Stale coverage" for a covered
/// entity while coverage is stale).
struct EstateCoverageBadge: View {
  let status: TargetStatus
  let coverage: CoverageClassification
  let staleness: CoverageStaleness?

  var body: some View { StatusLabel(Self.presentation(status, coverage: coverage, staleness: staleness)) }

  static func presentation(_ status: TargetStatus, coverage: CoverageClassification,
                           staleness: CoverageStaleness?) -> StatusPresentation {
    let base = StatusTables.targetStatus(.known(status))
    return StatusPresentation(tone: base.tone,
                              label: MonitoringStrings.inventoryCoverage(InventoryTree.label(coverage, staleness: staleness)),
                              symbol: base.symbol, variant: base.variant)
  }
}

/// The live badge: "Live <status>" (a missing live row reads unknown, never ok), "Suppressed" for a suppressed
/// entity, with a note when the live state is stale or unavailable.
struct EstateLiveBadge: View {
  let live: EstateLiveStatus

  var body: some View {
    AdaptiveStack(verticalAlignment: .center, spacing: 4) {
      StatusLabel(Self.presentation(live))
      if let note = live.staleNote, note != .notConfigured {
        Text(MonitoringStrings.inventoryLiveNote(note)).font(.caption).foregroundStyle(Tone.supportingText)
      }
    }
  }

  static func presentation(_ live: EstateLiveStatus) -> StatusPresentation {
    let base = StatusTables.targetStatus(.known(live.status))
    if live.status == .suppressed { return base }
    return StatusPresentation(tone: base.tone, label: MonitoringStrings.inventoryLive(String(localized: base.label)),
                              symbol: base.symbol, variant: base.variant)
  }
}

/// A service kind as an outline badge of its raw text.
private struct KindBadge: View {
  let kind: String

  var body: some View {
    Text(verbatim: kind)
      .font(.caption)
      .padding(.horizontal, 6)
      .padding(.vertical, 2)
      .overlay(Capsule().strokeBorder(Tone.supportingText))
  }
}

/// A declaration's source as `file:line`.
struct ProvenanceText: View {
  let provenance: Provenance

  var body: some View {
    Text(verbatim: Self.text(provenance))
      .font(.caption.monospaced())
      .foregroundStyle(Tone.supportingText)
      .fixedSize(horizontal: false, vertical: true)
  }

  static func text(_ provenance: Provenance) -> String { "\(provenance.file):\(provenance.line)" }
}

/// "Suppressed: <class> — <rationale>"; an unknown suppression class reads "Suppressed".
private struct SuppressionLine: View {
  let suppression: EstateSuppression

  var body: some View {
    Text(Self.text(suppression))
      .font(.footnote)
      .foregroundStyle(Tone.supportingText)
      .fixedSize(horizontal: false, vertical: true)
  }

  static func text(_ suppression: EstateSuppression) -> LocalizedStringResource {
    MonitoringStrings.inventorySuppression(RelationshipListView.suppressionClassText(suppression.class),
                                           suppression.rationale)
  }
}

/// The chosen relationships list, each row a stacked group of label/value rows, or its empty text.
private struct RelationshipListView: View {
  let list: RelationshipList
  let rows: RelationshipRows

  var body: some View {
    switch list {
    case .channels:
      if rows.channels.isEmpty { empty } else {
        ForEach(Array(rows.channels.enumerated()), id: \.element.id) { index, row in
          group(title: row.name, identifier: "estate.relationships.channel.\(index)") {
            KeyValueRow(label: Text(MonitoringStrings.fieldKind), value: row.kind.rawValue,
                        identifier: "estate.relationships.channel.\(index).kind")
            // The credential reference's display text only, never selectable.
            KeyValueRowView(label: Text(MonitoringStrings.fieldCredential),
                            identifier: "estate.relationships.channel.\(index).credential") {
              Text(verbatim: row.credentialDisplay).font(.body.monospaced()).textSelection(.disabled)
            }
            KeyValueRow(label: Text(MonitoringStrings.fieldSource), value: ProvenanceText.text(row.provenance),
                        monospaced: true, identifier: "estate.relationships.channel.\(index).source")
          }
        }
      }
    case .routing:
      if rows.routingOverrides.isEmpty { empty } else {
        ForEach(Array(rows.routingOverrides.enumerated()), id: \.element.id) { index, row in
          group(title: nil, identifier: "estate.relationships.routing.\(index)") {
            KeyValueRow(label: Text(MonitoringStrings.fieldSeverity), value: row.severity,
                        identifier: "estate.relationships.routing.\(index).severity")
            KeyValueRow(label: Text(MonitoringStrings.fieldChannels), value: row.channels.joined(separator: ", "),
                        identifier: "estate.relationships.routing.\(index).channels")
            KeyValueRow(label: Text(MonitoringStrings.fieldSource), value: ProvenanceText.text(row.provenance),
                        monospaced: true, identifier: "estate.relationships.routing.\(index).source")
          }
        }
      }
    case .suppressions:
      if rows.suppressions.isEmpty { empty } else {
        ForEach(Array(rows.suppressions.enumerated()), id: \.element.id) { index, row in
          group(title: nil, identifier: "estate.relationships.suppression.\(index)") {
            KeyValueRow(label: Text(MonitoringStrings.fieldTarget), value: row.target,
                        identifier: "estate.relationships.suppression.\(index).target")
            KeyValueRow(label: Text(MonitoringStrings.fieldClass),
                        value: Self.suppressionClassText(row.suppressionClass),
                        identifier: "estate.relationships.suppression.\(index).class")
            KeyValueRow(label: Text(MonitoringStrings.fieldRationale), value: row.rationale,
                        identifier: "estate.relationships.suppression.\(index).rationale")
            KeyValueRow(label: Text(MonitoringStrings.fieldSource), value: ProvenanceText.text(row.provenance),
                        monospaced: true, identifier: "estate.relationships.suppression.\(index).source")
          }
        }
      }
    }
  }

  private var empty: some View {
    Text(MonitoringStrings.relationshipsEmpty(list))
      .foregroundStyle(Tone.supportingText)
      .accessibilityIdentifier("estate.relationships.empty")
  }

  private func group<Content: View>(title: String?, identifier: String,
                                    @ViewBuilder content: () -> Content) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      if let title { Text(verbatim: title).font(.body.weight(.semibold)) }
      content()
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 6)
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier(identifier)
  }

  /// A known suppression class shows its raw value; an unknown one reads "Suppressed".
  static func suppressionClassText(_ value: OpenEnum<SuppressionClass>) -> String {
    value.known == nil ? String(localized: MonitoringStrings.unknownSuppressionClass) : value.rawValue
  }
}
