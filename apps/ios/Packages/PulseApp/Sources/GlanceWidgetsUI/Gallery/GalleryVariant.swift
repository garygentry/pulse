#if DEBUG
/// Rendering approximations: the widget rendering mode cannot be set from inside the app.
public enum GalleryVariant: String, CaseIterable, Sendable, Identifiable {
  /// Light appearance.
  case light
  /// Dark appearance.
  case dark
  /// Tinted approximation: dark, the content's luminance in the gallery tint asset colour, on black.
  case tinted
  /// StandBy night approximation: dark, monochrome red on black.
  case standByNight

  /// The raw value.
  public var id: String { rawValue }
}
#endif
