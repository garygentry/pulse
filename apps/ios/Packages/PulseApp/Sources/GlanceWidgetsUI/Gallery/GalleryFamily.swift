#if DEBUG
import CoreGraphics

/// Gallery families: every WidgetKit family the feature supports, plus StandBy and the control label.
public enum GalleryFamily: String, CaseIterable, Sendable, Identifiable {
  case systemSmall, systemMedium, systemLarge, accessoryCircular, accessoryRectangular, accessoryInline
  case standBy, controlLabel

  /// The raw value.
  public var id: String { rawValue }

  /// Approximate point size on a 6.1" iPhone. These are approximations, not WidgetKit's live metrics.
  public var size: CGSize {
    switch self {
    case .systemSmall: CGSize(width: 158, height: 158)
    case .systemMedium: CGSize(width: 338, height: 158)
    case .systemLarge: CGSize(width: 338, height: 354)
    case .accessoryCircular: CGSize(width: 72, height: 72)
    case .accessoryRectangular: CGSize(width: 160, height: 72)
    case .accessoryInline: CGSize(width: 234, height: 26)
    case .standBy: CGSize(width: 316, height: 316)
    case .controlLabel: CGSize(width: 64, height: 64)
    }
  }
}
#endif
