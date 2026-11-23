import AppShell
import MonitoringCore
import SwiftUI

/// The Overview grid's "Group by" and "Sort by" pickers. Side by side at default sizes, stacked at accessibility
/// sizes.
struct GroupControls: View {
  @Binding var groupBy: GroupMode
  @Binding var sortBy: SortMode

  var body: some View {
    AdaptiveStack(verticalAlignment: .center, spacing: 12) {
      Picker(selection: $groupBy) {
        ForEach(GroupMode.allCases, id: \.self) { mode in Text(Self.label(mode.rawValue)).tag(mode) }
      } label: {
        Text(MonitoringStrings.groupBy)
      }
      .pickerStyle(.menu)
      .accessibilityIdentifier("overview.groupBy")

      Picker(selection: $sortBy) {
        ForEach(SortMode.allCases, id: \.self) { mode in Text(Self.label(mode.rawValue)).tag(mode) }
      } label: {
        Text(MonitoringStrings.sortBy)
      }
      .pickerStyle(.menu)
      .accessibilityIdentifier("overview.sortBy")
    }
  }

  /// The option label for a group or sort mode raw value ("class", "status", "name").
  static func label(_ raw: String) -> LocalizedStringResource {
    switch raw {
    case GroupMode.class.rawValue: MonitoringStrings.modeClass
    case GroupMode.status.rawValue: MonitoringStrings.modeStatus
    default: MonitoringStrings.modeName
    }
  }
}

/// A group header: the class, status or host name, then the host count.
struct GroupHeader: View {
  let label: GroupLabel
  let hostCount: Int

  var body: some View {
    AdaptiveStack(verticalAlignment: .center, spacing: 8) {
      switch label {
      case .collectionClass(let collectionClass):
        HostCell.classText(collectionClass).font(.headline)
      case .status(let status):
        StatusLabel(StatusTables.targetStatus(.known(status)))
      case .name(let name):
        Text(verbatim: name).font(.headline).fixedSize(horizontal: false, vertical: true)
      }
      Text(MonitoringStrings.hostCount(hostCount)).font(.subheadline).foregroundStyle(Tone.supportingText)
    }
    .accessibilityElement(children: .combine)
    .accessibilityAddTraits(.isHeader)
  }
}
