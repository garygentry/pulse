/// The one DebugSupport symbol compiled in every configuration. Release guard tests assert it is `false`.
public enum DebugSupport {
  #if DEBUG
  /// `true`: this build has the debug mock allowance and state override.
  public static let isAvailable = true
  #else
  /// `false`: Release has no debug mechanism at all.
  public static let isAvailable = false
  #endif
}
