import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// Rectangular Lock Screen widget: nickname, "as of" and a stale glyph; the count or state text; the most severe
/// firing alert's name. One tap target that opens Firing.
public struct RectangularWidgetView: View {
  private let entry: GlanceEntry

  /// - Parameter entry: the entry to render; the view reads nothing else.
  public init(entry: GlanceEntry) {
    self.entry = entry
  }

  public var body: some View {
    let content = WidgetContent(entry)
    VStack(alignment: .leading, spacing: 1) {
      HStack(spacing: 4) {
        WidgetHeader(entry: entry)
        if let glyph = content.staleGlyph {
          Image(systemName: glyph)
            .imageScale(.small)
        }
      }
      Label {
        Text(content.compactText)
          .font(.headline.weight(.semibold))
          .lineLimit(content.count == nil ? 2 : 1)
          .minimumScaleFactor(0.8)
      } icon: {
        Image(systemName: content.badge.symbol)
          .widgetAccentable()
      }
      if let first = firstAlertName(content) {
        Text(verbatim: first)
          .font(.caption)
          .lineLimit(1)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
    .widgetTextCap(.accessoryRectangular)
    .widgetURL(WidgetTapTargets.background(for: entry, family: .accessoryRectangular))
    .containerBackground(Color.clear, for: .widget)
  }

  /// The first (most severe, in server order) firing alert's name, when the state shows a count.
  private func firstAlertName(_ content: WidgetContent) -> String? {
    guard let count = content.count, count > 0, let overview = content.presentation.overview else { return nil }
    return WidgetAlertList.rows(overview, limit: 1).rows.first?.name
  }
}
