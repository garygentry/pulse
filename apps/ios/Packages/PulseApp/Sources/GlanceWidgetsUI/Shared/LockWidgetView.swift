import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// The Lock Screen widget: picks the circular, rectangular or inline view for the widget family.
public struct LockWidgetView: View {
  private let entry: GlanceEntry
  private let family: WidgetFamily?
  @Environment(\.widgetFamily) private var environmentFamily

  /// Renders for the family WidgetKit gives the view.
  public init(entry: GlanceEntry) {
    self.entry = entry
    family = nil
  }

  /// Renders for an explicit family, so a view can be shown outside WidgetKit (the debug widget gallery).
  public init(entry: GlanceEntry, family: WidgetFamily) {
    self.entry = entry
    self.family = family
  }

  public var body: some View {
    let family = family ?? environmentFamily
    // Compared, not switched: the family set grows with each SDK.
    if family == .accessoryCircular {
      CircularWidgetView(entry: entry)
    } else if family == .accessoryInline {
      InlineWidgetView(entry: entry)
    } else {
      RectangularWidgetView(entry: entry)
    }
  }
}
