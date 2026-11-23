import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// Firing memo key: the applied value's receive time and the facet selection.
struct FiringKey: Equatable {
  let receivedAt: Date
  let selection: FacetSelection

  init(_ receivedAt: Date, _ selection: FacetSelection) {
    self.receivedAt = receivedAt
    self.selection = selection
  }
}

/// Every alert row in server order, narrowed by the session's filters. Rows are never re-sorted; derivations are
/// memoised per applied value and selection.
struct FiringTab: View {
  let payload: AlertsPayload
  let receivedAt: Date
  @Bindable var session: MonitoringSession
  @Binding var showsFacets: Bool
  @State private var rowsMemo = DerivationMemo<Date, [ActiveAlert]>()
  @State private var visibleMemo = DerivationMemo<FiringKey, [ActiveAlert]>()

  var body: some View {
    let selection = session.alertFilters
    let all = rowsMemo.value(for: receivedAt) { FiringList.rows(payload) }
    let visible = visibleMemo.value(for: FiringKey(receivedAt, selection)) {
      FiringList.visibleRows(payload, selection: selection)
    }
    let state = ContentState.decide(hasValue: true, totalCount: all.count, visibleCount: visible.count,
                                    activeFilterCount: selection.activeCount,
                                    part: Self.firingDecisionPart(payload), reason: .noFiringAlerts)
    List {
      Section {
        LastUpdatedText(since: receivedAt)
        PartMarker(state: PartState(payload.alertmanager), source: MonitoringStrings.sourceAlertmanager,
                   clock: session.clock, identifier: "alerts.source.alertmanager")
        PartMarker(state: PartState(payload.vmalert), source: MonitoringStrings.sourceVmalert,
                   clock: session.clock, identifier: "alerts.source.vmalert")
        if !selection.isEmpty {
          ActiveFiltersRow(shown: visible.count, total: all.count, count: selection.activeCount,
                           onEdit: { showsFacets = true }, onClear: { session.alertFilters = .none })
        }
      }
      switch state {
      case .filteredEmpty(let count):
        EmptyListView(kind: .filteredEmpty(activeFilterCount: count),
                      onClearFilters: { session.alertFilters = .none },
                      identifier: "alerts.firing.filteredEmpty",
                      filteredCopy: (MonitoringStrings.firingFilteredTitle, MonitoringStrings.firingFilteredMessage))
          .listRowSeparator(.hidden)
      case .empty(let reason):
        EmptyListView(kind: .empty(reason), onClearFilters: nil, identifier: "alerts.firing.empty")
          .listRowSeparator(.hidden)
      case .content where all.isEmpty:
        EmptyListView(kind: .unavailable(title: MonitoringStrings.firingUnavailableTitle,
                                         message: MonitoringStrings.firingUnavailableMessage),
                      onClearFilters: nil, identifier: "alerts.firing.unavailable")
          .listRowSeparator(.hidden)
      case .content, .loading:
        Section {
          ForEach(Array(visible.enumerated()), id: \.element.fingerprint) { index, alert in
            NavigationLink(value: MonitoringDestination.alert(fingerprint: alert.fingerprint)) {
              FiringRow(alert: alert)
            }
            .accessibilityHint(Text(MonitoringStrings.hintOpenAlert))
            .accessibilityIdentifier("alerts.firing.row.\(index)")
          }
        } footer: {
          IncompleteMarker(count: payload.alerts.count, cap: ContractLimits.alerts,
                           identifier: "alerts.firing.incomplete")
        }
      }
    }
    .listStyle(.plain)
    .refreshable { await session.alerts.refresh() }
    .accessibilityIdentifier("alerts.firing.list")
  }

  /// The part that decides whether an empty list is an all-clear: Alertmanager when it is not current, else vmalert.
  static func firingDecisionPart(_ payload: AlertsPayload) -> PartState {
    let alertmanager = PartState(payload.alertmanager)
    return alertmanager.isCurrent ? PartState(payload.vmalert) : alertmanager
  }
}

/// "Filters" with the active count in its title, so the count is visible at every size and read by VoiceOver.
struct FilterButton: View {
  let count: Int
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Label {
        Text(MonitoringStrings.filtersButton(count))
      } icon: {
        Image(systemName: count == 0 ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
          .accessibilityHidden(true)
      }
      .labelStyle(.titleAndIcon)
    }
    .accessibilityValue(Text(MonitoringStrings.activeFilterCount(count)))
    .accessibilityIdentifier("alerts.filters")
  }
}

/// "Showing 4 of 12 firing alerts · 3 active", which opens the sheet, and "Clear all".
struct ActiveFiltersRow: View {
  let shown: Int
  let total: Int
  let count: Int
  let onEdit: () -> Void
  let onClear: () -> Void

  var body: some View {
    AdaptiveStack(verticalAlignment: .center, spacing: 12) {
      Button(action: onEdit) {
        Text(verbatim: Self.summary(shown: shown, total: total, count: count))
          .font(.subheadline)
          .fixedSize(horizontal: false, vertical: true)
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .buttonStyle(.plain)
      Button(action: onClear) { Text(MonitoringStrings.clearAll) }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("alerts.clearFilters")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("alerts.activeFilters")
  }

  static func summary(shown: Int, total: Int, count: Int) -> String {
    String(localized: MonitoringStrings.filtersSummary(shown, total)) + " · "
      + String(localized: MonitoringStrings.activeFilterCount(count))
  }
}
