import Foundation
import PulseKit
import StatusUI
import SwiftUI

/// One firing alert: severity (symbol + text, never colour alone), the alert name and the target when present. Two
/// lines, the name on the first so it gets the width; one line with the target at its end (large at the default size, so
/// eight rows fit); or three, with name, severity and target on a line each (medium at accessibility sizes, which shows one row
/// in a narrow column).
struct AlertRowView: View {
  let row: OverviewAlertSummary
  var lines: Lines = .two

  enum Lines { case one, two, three }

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
    Group {
      switch lines {
      case .one:
        HStack(alignment: .firstTextBaseline, spacing: 4) {
          symbol
          severityText
          name.layoutPriority(1)
          Spacer(minLength: 4)
          target
        }
      case .two:
        VStack(alignment: .leading, spacing: 1) {
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            symbol
            name
          }
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            severityText
            target
          }
        }
      case .three:
        VStack(alignment: .leading, spacing: 1) {
          name
          HStack(alignment: .firstTextBaseline, spacing: 4) {
            symbol
            severityText
          }
          target
        }
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(row)))
  }

  private var symbol: some View {
    Image(systemName: Self.severity(row).symbol)
      .imageScale(.small)
      .toneStyle(Self.severity(row).tone)
  }

  private var severityText: some View {
    Text(Self.severity(row).label)
      .font(.caption2.weight(.semibold))
      .toneStyle(Self.severity(row).tone)
      .fixedSize()
  }

  private var name: some View {
    Text(verbatim: row.name)
      .font(.subheadline.weight(.semibold))
      .lineLimit(1)
      .minimumScaleFactor(0.75)
  }

  @ViewBuilder private var target: some View {
    if let target = row.target {
      Text(verbatim: target.id)
        .font(.caption)
        .toneStyle(.neutral)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }
  }
}
