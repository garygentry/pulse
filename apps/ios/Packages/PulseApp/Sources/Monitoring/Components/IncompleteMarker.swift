import AppShell
import MonitoringCore
import SwiftUI

/// "May be incomplete — showing N", shown only when a list reached its contract cap.
struct IncompleteMarker: View {
  let count: Int
  let cap: Int
  let identifier: String

  /// Whether the marker shows for `count` rows under `cap`.
  static func isShown(count: Int, cap: Int) -> Bool { ListCompleteness.mayBeIncomplete(count: count, cap: cap) }

  var body: some View {
    if Self.isShown(count: count, cap: cap) {
      Label { Text(MonitoringStrings.mayBeIncomplete(count)) } icon: { Image(systemName: "ellipsis.circle") }
        .font(.footnote)
        .foregroundStyle(Tone.supportingText)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }
  }
}
