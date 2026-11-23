import MonitoringCore
import PulseKit
import SwiftUI

/// The ranges a chart offers. Hidden when fewer than two are offered; segmented at default sizes and a menu at
/// accessibility sizes.
struct ChartRangePicker: View {
  /// The offered ranges (unknown ranges already dropped).
  let offered: [RangeID]
  /// The operator's choice; `nil` follows the server.
  @Binding var selection: RangeID?
  /// The response's range, highlighted when `selection` is `nil`.
  let shown: RangeID?
  /// `chart.<query>.range`.
  let identifier: String

  @Environment(\.dynamicTypeSize) private var typeSize

  /// `true` when the picker is shown.
  static func isShown(_ offered: [RangeID]) -> Bool { offered.count >= 2 }

  /// The range the picker highlights: the choice, else the server's range, else the first offered.
  static func highlighted(offered: [RangeID], selection: RangeID?, shown: RangeID?) -> RangeID? {
    selection ?? shown ?? offered.first
  }

  var body: some View {
    if Self.isShown(offered), let current = Self.highlighted(offered: offered, selection: selection, shown: shown) {
      let binding = Binding<RangeID>(get: { current }, set: { selection = $0 })
      let picker = Picker(selection: binding) {
        ForEach(offered, id: \.self) { range in
          Text(MonitoringStrings.chartRange(range))
            .accessibilityLabel(Text(MonitoringStrings.chartRangeSpoken(range)))
            .tag(range)
        }
      } label: {
        Text(MonitoringStrings.chartRangeLabel)
      }
      Group {
        if typeSize.isAccessibilitySize {
          picker.pickerStyle(.menu)
        } else {
          picker.pickerStyle(.segmented)
        }
      }
      .accessibilityIdentifier(identifier)
    }
  }
}
