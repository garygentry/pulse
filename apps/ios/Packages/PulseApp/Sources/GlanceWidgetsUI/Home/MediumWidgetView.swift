import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// Medium Home Screen widget: a summary column (nickname, count, badge, "as of") that opens Firing, and the first
/// firing alerts, each opening its alert, with "+N more". The rest of the widget opens Home.
public struct MediumWidgetView: View {
  private let entry: GlanceEntry

  /// - Parameter entry: the entry to render; the view reads nothing else.
  public init(entry: GlanceEntry) {
    self.entry = entry
  }

  public var body: some View {
    let content = WidgetContent(entry)
    MediumColumnsLayout {
      OptionalLink(destination: WidgetTapTargets.count(for: entry)) {
        WidgetSummary(content: content)
      }
      // A container of its own, so the column exists even when the state lists no alerts.
      VStack(spacing: 0) {
        WidgetAlertRows(content: content, family: .systemMedium)
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
    .widgetTextCap(.systemMedium)
    .widgetURL(WidgetTapTargets.background(for: entry, family: .systemMedium))
    .containerBackground(.fill.tertiary, for: .widget)
  }
}
