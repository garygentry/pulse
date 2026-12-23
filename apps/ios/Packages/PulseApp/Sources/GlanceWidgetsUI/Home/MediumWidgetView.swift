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
    GeometryReader { proxy in
      HStack(alignment: .top, spacing: 12) {
        OptionalLink(destination: WidgetTapTargets.count(for: entry)) {
          VStack(alignment: .leading, spacing: 3) {
            WidgetHeader(entry: entry, showsAsOf: false)
            Spacer(minLength: 0)
            if content.count != nil {
              WidgetCountText(count: content.count)
            }
            WidgetStateBadge(state: entry.state, now: entry.date)
            AsOfLabel(fetchedAt: content.presentation.asOf, now: entry.date)
          }
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
        }
        .frame(width: max(0, proxy.size.width * 0.4))
        WidgetAlertRows(content: content, family: .systemMedium)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
    }
    .widgetTextCap(.systemMedium)
    .widgetURL(WidgetTapTargets.background(for: entry, family: .systemMedium))
    .containerBackground(.fill.tertiary, for: .widget)
  }
}
