import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// The six facets in canonical order, each a multi-select section. Edits apply live to the bound selection (the
/// session's filters); the sheet holds no copy. Values combine OR within a facet and AND across facets.
struct FacetSheet: View {
  /// `nil` before the first alerts value: only selected values are listed, so they stay clearable.
  let payload: AlertsPayload?
  @Binding var selection: FacetSelection
  @Environment(\.dismiss) private var dismiss
  @State private var valuesMemo = DerivationMemo<AlertsPayload?, [Facet: [String]]>()

  var body: some View {
    let available = valuesMemo.value(for: payload) { payload.map(AlertFacets.values) ?? [:] }
    NavigationStack {
      List {
        ForEach(Facet.allCases, id: \.self) { facet in
          let options = Self.options(facet, available: available[facet] ?? [], selected: selection.values[facet] ?? [])
          if !options.isEmpty {
            Section {
              ForEach(Array(options.enumerated()), id: \.element) { index, value in
                FacetOptionRow(label: Self.label(facet, value), isOn: binding(value, in: facet))
                  .accessibilityIdentifier("alerts.facet.\(facet.rawValue).value.\(index)")
              }
            } header: {
              // On the header, not the Section: a Section is not an element, so its identifier would replace the
              // value rows' own.
              Text(MonitoringStrings.facetTitle(facet)).accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("alerts.facet.\(facet.rawValue)")
            }
          }
        }
      }
      // On the list (an element), so it does not replace the rows' or the toolbar buttons' identifiers.
      .accessibilityIdentifier("alerts.facetSheet")
      .navigationTitle(Text(MonitoringStrings.filtersTitle(selection.activeCount)))
      .navigationBarTitleDisplayMode(.inline)
      .toolbar {
        ToolbarItem(placement: .cancellationAction) {
          Button { selection = .none } label: { Text(MonitoringStrings.clearAll) }
            .disabled(selection.isEmpty)
            .accessibilityIdentifier("alerts.facetSheet.clearAll")
        }
        ToolbarItem(placement: .confirmationAction) {
          Button { dismiss() } label: { Text(MonitoringStrings.done) }
            .accessibilityIdentifier("alerts.facetSheet.done")
        }
      }
    }
    .presentationDetents([.medium, .large])
  }

  private func binding(_ value: String, in facet: Facet) -> Binding<Bool> {
    Binding {
      selection.values[facet]?.contains(value) ?? false
    } set: { isOn in
      let current = selection.values[facet]?.contains(value) ?? false
      if isOn != current { selection.toggle(value, in: facet) }
    }
  }

  /// The payload's values for `facet` in first-seen order, then selected values absent from them (sorted by UTF-16
  /// code units, so the order is stable), so every active filter stays visible and clearable. Severity values are raw
  /// strings: an unknown severity such as `page` is listed under its own value.
  static func options(_ facet: Facet, payload: AlertsPayload?, selected: Set<String>) -> [String] {
    options(facet, available: payload.map { AlertFacets.values($0)[facet] ?? [] } ?? [], selected: selected)
  }

  static func options(_ facet: Facet, available: [String], selected: Set<String>) -> [String] {
    let present = Set(available)
    let absent = selected.subtracting(present).sorted { $0.utf16.lexicographicallyPrecedes($1.utf16) }
    return available + absent
  }

  /// The ack facet reads "Acked" / "Not acked"; every other value is shown verbatim.
  /// Server values are returned as-is, never looked up as localisation keys.
  static func label(_ facet: Facet, _ value: String) -> String {
    if facet == .ack {
      if value == AlertFacets.acked { return String(localized: MonitoringStrings.facetAcked) }
      if value == AlertFacets.unacked { return String(localized: MonitoringStrings.facetUnacked) }
    }
    return value
  }
}

/// A checkmark row for one facet value, with the selected trait when on.
struct FacetOptionRow: View {
  let label: String
  @Binding var isOn: Bool

  var body: some View {
    Button { isOn.toggle() } label: {
      HStack {
        Text(verbatim: label).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
        Spacer(minLength: 8)
        if isOn {
          Image(systemName: "checkmark").accessibilityHidden(true)
        }
      }
      .contentShape(Rectangle())
    }
    .accessibilityAddTraits(isOn ? .isSelected : [])
  }
}
