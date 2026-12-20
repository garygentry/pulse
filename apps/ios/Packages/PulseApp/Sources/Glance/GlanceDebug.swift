/// The one debug symbol in Glance compiled in every configuration. Release guard tests assert it is `false`.
/// Every other debug-only Glance value lives under `#if DEBUG`.
public enum GlanceDebug {
  #if DEBUG
  /// `true`: this build may carry Glance debug wiring (mock transport, synthetic tokens).
  public static let isAvailable = true
  #else
  /// `false`: Release has no Glance debug mechanism at all.
  public static let isAvailable = false
  #endif
}
