import SwiftUI
import WidgetKit

/// The largest text size each family draws at. A widget can neither grow nor scroll: above these sizes its content is
/// taller than the widget and is cut off, and a badge in a narrow column wraps letter by letter. VoiceOver always
/// reads the whole content, whatever the size.
enum WidgetTextCap {
  static func size(for family: WidgetFamily) -> DynamicTypeSize {
    // The home families show less as the text grows (`WidgetSummary`, fewer alert rows). The accessory families fill
    // their space at the default size.
    [.systemSmall, .systemMedium, .systemLarge].contains(family) ? .accessibility1 : .large
  }
}

extension View {
  /// Limits Dynamic Type to `WidgetTextCap.size(for:)`. Apply it outside every view that reads the text size.
  func widgetTextCap(_ family: WidgetFamily) -> some View {
    dynamicTypeSize(...WidgetTextCap.size(for: family))
  }
}
