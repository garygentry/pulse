import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// Circular Lock Screen widget: the state symbol and the count (or a dash), with a clock glyph when stale. No
/// nickname is drawn, but VoiceOver names the server. One tap target that opens Firing.
public struct CircularWidgetView: View {
  private let entry: GlanceEntry

  /// - Parameter entry: the entry to render; the view reads nothing else.
  public init(entry: GlanceEntry) {
    self.entry = entry
  }

  public var body: some View {
    let content = WidgetContent(entry)
    ZStack {
      AccessoryWidgetBackground()
      VStack(spacing: 0) {
        Image(systemName: content.badge.symbol)
          .imageScale(.small)
          .widgetAccentable()
        WidgetCountText(count: content.count, font: .system(.title3, design: .rounded).bold())
      }
    }
    .overlay(alignment: .topTrailing) {
      if let glyph = content.staleGlyph {
        Image(systemName: glyph)
          .font(.caption2.weight(.semibold))
      }
    }
    .widgetTextCap(.accessoryCircular)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: content.accessibilityLabel))
    .widgetURL(WidgetTapTargets.background(for: entry, family: .accessoryCircular))
    .containerBackground(Color.clear, for: .widget)
  }
}
