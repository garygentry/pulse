import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// Inline Lock Screen widget: one line, "{n} firing" with the state symbol (the stale glyph when stale), or the
/// state text. Inline shows one text and one image, so staleness is also in the text. One tap target that opens
/// Firing.
public struct InlineWidgetView: View {
  private let entry: GlanceEntry

  /// - Parameter entry: the entry to render; the view reads nothing else.
  public init(entry: GlanceEntry) {
    self.entry = entry
  }

  public var body: some View {
    let content = WidgetContent(entry)
    let symbol = content.staleGlyph ?? content.badge.symbol
    Label {
      Text(content.compactText)
    } icon: {
      Image(systemName: symbol)
    }
    .lineLimit(1)
    .minimumScaleFactor(0.7)
    .widgetTextCap(.accessoryInline)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
    .widgetURL(WidgetTapTargets.background(for: entry, family: .accessoryInline))
    .containerBackground(Color.clear, for: .widget)
  }
}
