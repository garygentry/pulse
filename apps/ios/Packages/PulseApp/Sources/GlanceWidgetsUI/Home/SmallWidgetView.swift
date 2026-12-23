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
    WidgetSummary(content: WidgetContent(entry))
      .widgetTextCap(.systemSmall)
      .widgetURL(WidgetTapTargets.background(for: entry, family: .systemSmall))
      .containerBackground(.fill.tertiary, for: .widget)
  }
}
