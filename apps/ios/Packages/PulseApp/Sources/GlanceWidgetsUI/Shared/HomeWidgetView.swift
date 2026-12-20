import Foundation
import GlanceCore
import SwiftUI
import WidgetKit

/// The Home Screen widget: picks the small, medium or large view for the widget family.
public struct HomeWidgetView: View {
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
    if family == .systemSmall {
      SmallWidgetView(entry: entry)
    } else if family == .systemLarge || family == .systemExtraLarge {
      LargeWidgetView(entry: entry)
    } else if family == .systemMedium {
      MediumWidgetView(entry: entry)
    } else {
      SmallWidgetView(entry: entry)
    }
  }
}
