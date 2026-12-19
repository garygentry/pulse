import Foundation

/// The kinds of glanceable surface the widget extension declares, shared with the app so it can ask WidgetKit to
/// reload them. The raw values are persisted by WidgetKit with every placed widget, so they must never change.
public enum GlanceWidgetKind: String, CaseIterable, Sendable, Codable {
  /// The Home Screen widget (small, medium and large families).
  case home = "PulseHomeWidget"
  /// The Lock Screen widget (circular, rectangular and inline accessory families).
  case lock = "PulseLockWidget"
  /// The Control Center control that shows the firing count.
  case firingControl = "PulseFiringControl"

  /// True for the Control Center control, which reloads through ControlCenter, not WidgetCenter.
  public var isControl: Bool { self == .firingControl }
}
