import Foundation
import MonitoringCore
import PulseKit

/// The bounded alert list of one widget.
public struct WidgetAlertList: Sendable, Equatable {
  /// The first `limit` rows of `FiringStrip.rows(overview)`, in server order (no re-sort, no filter).
  public let rows: [OverviewAlertSummary]
  /// `total - rows.count`; the "+N more" value. 0 hides the line.
  public let moreCount: Int
  /// `FiringStrip`'s `mayBeIncomplete` (list at the contract cap); the UI shows "+N or more" wording.
  public let mayBeIncomplete: Bool

  public init(rows: [OverviewAlertSummary], moreCount: Int, mayBeIncomplete: Bool) {
    self.rows = rows
    self.moreCount = moreCount
    self.mayBeIncomplete = mayBeIncomplete
  }

  /// `limit` is clamped to `0...`. Pure; O(limit). The server already orders alerts most severe first, then newest,
  /// so the widget matches Overview without client sorting.
  public static func rows(_ overview: OverviewSnapshotV2, limit: Int) -> WidgetAlertList {
    let all = FiringStrip.rows(overview)
    let shown = Array(all.prefix(max(0, limit)))
    let mayBeIncomplete = ListCompleteness.mayBeIncomplete(count: all.count, cap: ContractLimits.overviewAlerts)
    return WidgetAlertList(rows: shown, moreCount: all.count - shown.count, mayBeIncomplete: mayBeIncomplete)
  }
}

/// SwiftUI-free mirror of `DynamicTypeSize` (same 12 cases, same order). The widget UI maps exhaustively.
public enum WidgetTextSize: Int, CaseIterable, Sendable, Comparable {
  case xSmall, small, medium, large, xLarge, xxLarge, xxxLarge
  case accessibility1, accessibility2, accessibility3, accessibility4, accessibility5

  public static func < (lhs: WidgetTextSize, rhs: WidgetTextSize) -> Bool { lhs.rawValue < rhs.rawValue }
}

/// Families that list alerts.
public enum WidgetListFamily: Sendable, CaseIterable { case medium, large }

extension WidgetAlertList {
  /// Rows to show for a family at a text size. Never below 1.
  public static func limit(for family: WidgetListFamily, textSize: WidgetTextSize) -> Int {
    let rows: Int
    switch (family, textSize) {
    case (.medium, ...WidgetTextSize.large): rows = WidgetListLimits.medium
    case (.large, ...WidgetTextSize.large): rows = WidgetListLimits.large
    case (.medium, ...WidgetTextSize.xxxLarge): rows = 3
    // Above the default size a large row takes two lines, so about half as many fit.
    case (.large, ...WidgetTextSize.xxLarge): rows = 4
    case (.medium, ...WidgetTextSize.accessibility2): rows = 2
    case (.medium, _): rows = 1
    case (.large, _): rows = 3
    }
    return max(1, rows)
  }
}
