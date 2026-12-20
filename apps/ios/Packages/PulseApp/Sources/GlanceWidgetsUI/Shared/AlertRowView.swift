import Foundation
import PulseKit
import StatusUI
import SwiftUI

/// One firing alert: severity (symbol + text, never colour alone), the alert name and the target when present.
struct AlertRowView: View {
  let row: OverviewAlertSummary

  /// The severity presentation from StatusUI's alert-severity table.
  static func severity(_ row: OverviewAlertSummary) -> StatusPresentation {
    StatusTables.alertSeverity(row.severity.rawValue)
  }

  /// VoiceOver: "{severity}, {name}, {target}".
  static func accessibilityLabel(_ row: OverviewAlertSummary) -> String {
    let severity = String(localized: severity(row).label)
    if let target = row.target {
      return String(localized: GlanceWidgetsStrings.accessibilityRowTarget(severity, row.name, target.id))
    }
    return String(localized: GlanceWidgetsStrings.accessibilityRow(severity, row.name))
  }

  var body: some View {
    let severity = Self.severity(row)
    VStack(alignment: .leading, spacing: 1) {
      HStack(alignment: .firstTextBaseline, spacing: 4) {
        Image(systemName: severity.symbol)
          .imageScale(.small)
          .toneStyle(severity.tone)
        Text(severity.label)
          .font(.caption2.weight(.semibold))
          .toneStyle(severity.tone)
        Text(verbatim: row.name)
          .font(.subheadline.weight(.semibold))
          .lineLimit(1)
      }
      if let target = row.target {
        Text(verbatim: target.id)
          .font(.caption)
          .foregroundStyle(.secondary)
          .lineLimit(1)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(row)))
  }
}
