import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// Small Home Screen widget (also StandBy): nickname, the firing count, the state badge and "as of". One tap target
/// that opens Firing.
public struct SmallWidgetView: View {
  private let entry: GlanceEntry

  /// - Parameter entry: the entry to render; the view reads nothing else.
  public init(entry: GlanceEntry) {
    self.entry = entry
  }

  public var body: some View {
    let content = WidgetContent(entry)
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
    .widgetTextCap(.systemSmall)
    .widgetURL(WidgetTapTargets.background(for: entry, family: .systemSmall))
    .containerBackground(.fill.tertiary, for: .widget)
  }
}
