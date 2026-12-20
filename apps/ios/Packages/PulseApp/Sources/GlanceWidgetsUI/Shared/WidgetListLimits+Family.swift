import GlanceCore
import SwiftUI
import WidgetKit

extension WidgetListLimits {
  /// The list family a WidgetKit family uses, or nil for families that show no list.
  public static func listFamily(_ family: WidgetFamily) -> WidgetListFamily? {
    // Compared, not switched: the family set grows with each SDK (extra-large portrait), and only two families list.
    if family == .systemMedium { return .medium }
    if family == .systemLarge || family == .systemExtraLarge { return .large }
    return nil
  }

  /// GlanceCore's text size for a SwiftUI Dynamic Type size (same 12 steps).
  public static func textSize(_ size: DynamicTypeSize) -> WidgetTextSize {
    switch size {
    case .xSmall: .xSmall
    case .small: .small
    case .medium: .medium
    case .large: .large
    case .xLarge: .xLarge
    case .xxLarge: .xxLarge
    case .xxxLarge: .xxxLarge
    case .accessibility1: .accessibility1
    case .accessibility2: .accessibility2
    case .accessibility3: .accessibility3
    case .accessibility4: .accessibility4
    case .accessibility5: .accessibility5
    @unknown default: .large
    }
  }

  /// Rows a family shows at a text size: GlanceCore's table for list families, 0 for the others.
  public static func rows(for family: WidgetFamily, dynamicTypeSize: DynamicTypeSize) -> Int {
    guard let list = listFamily(family) else { return 0 }
    return WidgetAlertList.limit(for: list, textSize: textSize(dynamicTypeSize))
  }

  /// "+N more" for a trimmed list, or nil when every alert is shown.
  public static func moreLine(for list: WidgetAlertList) -> LocalizedStringResource? {
    list.moreCount > 0 ? GlanceWidgetsStrings.moreAlerts(list.moreCount) : nil
  }
}
