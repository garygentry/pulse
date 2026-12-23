import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// Large Home Screen widget: header with "as of", the count and badge (opening Firing), then the firing alerts, each
/// opening its alert, with "+N more". The rest of the widget opens Home.
public struct LargeWidgetView: View {
  private let entry: GlanceEntry

  /// - Parameter entry: the entry to render; the view reads nothing else.
  public init(entry: GlanceEntry) {
    self.entry = entry
  }

  public var body: some View {
    let content = WidgetContent(entry)
    VStack(alignment: .leading, spacing: 8) {
      OptionalLink(destination: WidgetTapTargets.count(for: entry)) {
        VStack(alignment: .leading, spacing: 4) {
          WidgetHeader(entry: entry)
          HStack(alignment: .firstTextBaseline, spacing: 8) {
            if content.count != nil {
              WidgetCountText(count: content.count)
            }
            WidgetStateBadge(state: entry.state, now: entry.date)
            Spacer(minLength: 0)
          }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
      }
      Divider()
      WidgetAlertRows(content: content, family: .systemLarge)
      Spacer(minLength: 0)
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .widgetTextCap(.systemLarge)
    .widgetURL(WidgetTapTargets.background(for: entry, family: .systemLarge))
    .containerBackground(.fill.tertiary, for: .widget)
  }
}
