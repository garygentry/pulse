import AppShell
import ConnectionStore
import MonitoringCore
import PulseKit
import SwiftUI

/// The Overview grid memo key: the applied snapshot and the layout choice.
struct OverviewGridKey: Equatable {
  let snapshot: OverviewSnapshotV2
  let groupBy: GroupMode
  let sortBy: SortMode

  init(_ snapshot: OverviewSnapshotV2, _ groupBy: GroupMode, _ sortBy: SortMode) {
    self.snapshot = snapshot
    self.groupBy = groupBy
    self.sortBy = sortBy
  }
}

/// Hosts with their services nested, grouped and sorted as the web does. Group and sort apply to every server;
/// collapsed groups are kept per server.
struct OverviewGridView: View {
  let snapshot: OverviewSnapshotV2
  let server: ServerID
  let preferences: ViewPreferences
  @State private var layout: ViewPreferences.Overview
  @State private var collapsed: Set<String>
  /// Recomputes `OverviewGrid.groups` only when the snapshot or the layout changes. A plain class, so filling it
  /// during `body` never invalidates the view.
  @State private var memo = DerivationMemo<OverviewGridKey, [OverviewGroup]>()
  /// Stored collapse ids are pruned once per session, against the first non-empty estate.
  @State private var reconciled = false

  init(snapshot: OverviewSnapshotV2, server: ServerID, preferences: ViewPreferences) {
    self.snapshot = snapshot
    self.server = server
    self.preferences = preferences
    _layout = State(initialValue: preferences.overview)
    _collapsed = State(initialValue: preferences.collapsed(for: server))
  }

  var body: some View {
    let groups = Self.groups(snapshot, layout: layout, memo: memo)
    VStack(alignment: .leading, spacing: 12) {
      GroupControls(groupBy: $layout.groupBy, sortBy: $layout.sortBy)
      if groups.isEmpty {
        EmptyListView(kind: .empty(.noHosts), onClearFilters: nil, identifier: "overview.grid.empty")
      }
      ForEach(Array(groups.enumerated()), id: \.element.id) { gi, group in
        DisclosureGroup(isExpanded: expansion(group.id)) {
          LazyVStack(alignment: .leading, spacing: 8) {
            ForEach(Array(group.hosts.enumerated()), id: \.element.id) { hi, row in
              HostCell(row: row, groupIndex: gi, hostIndex: hi)
            }
          }
        } label: {
          GroupHeader(label: group.label, hostCount: group.hosts.count)
        }
        .accessibilityIdentifier("overview.group.\(gi)")
      }
      IncompleteMarker(count: snapshot.hosts.count, cap: ContractLimits.overviewHosts,
                       identifier: "overview.grid.incompleteHosts")
      IncompleteMarker(count: Self.serviceCount(snapshot), cap: ContractLimits.overviewServices,
                       identifier: "overview.grid.incompleteServices")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("overview.grid")
    .onChange(of: layout) { _, new in preferences.overview = new }
    .onChange(of: snapshot.hosts.isEmpty, initial: true) { _, isEmpty in
      guard !reconciled, !isEmpty else { return }
      reconciled = true
      preferences.reconcile(server: server, existing: Self.allGroupIDs(snapshot))
      collapsed = preferences.collapsed(for: server)
    }
  }

  /// The groups for the current layout, through the memo.
  static func groups(_ snapshot: OverviewSnapshotV2, layout: ViewPreferences.Overview,
                     memo: DerivationMemo<OverviewGridKey, [OverviewGroup]>) -> [OverviewGroup] {
    memo.value(for: OverviewGridKey(snapshot, layout.groupBy, layout.sortBy)) {
      OverviewGrid.groups(snapshot, groupBy: layout.groupBy, sortBy: layout.sortBy)
    }
  }

  /// Every group id any grouping mode can produce for `snapshot`, so a collapse stored under another mode survives.
  static func allGroupIDs(_ snapshot: OverviewSnapshotV2) -> Set<String> {
    var ids = Set<String>()
    for mode in GroupMode.allCases {
      for group in OverviewGrid.groups(snapshot, groupBy: mode, sortBy: .name) { ids.insert(group.id) }
    }
    return ids
  }

  /// Services across every host.
  static func serviceCount(_ snapshot: OverviewSnapshotV2) -> Int {
    snapshot.hosts.reduce(0) { $0 + $1.services.count }
  }

  /// Expanded unless collapsed; a toggle stores the new set for this server.
  private func expansion(_ id: String) -> Binding<Bool> {
    Binding(
      get: { !collapsed.contains(id) },
      set: { expanded in
        var next = collapsed
        if expanded { next.remove(id) } else { next.insert(id) }
        collapsed = next
        preferences.setCollapsed(next, for: server)
      }
    )
  }
}
