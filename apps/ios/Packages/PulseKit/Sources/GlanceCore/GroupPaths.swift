import Foundation

/// Relative paths inside the app-group container. No I/O; the container lookup lives elsewhere.
public enum GroupPaths {
  public static let root = "glance"
  public static let mirror = "glance/mirror.json"
  public static let follows = "glance/follows.json"

  /// `glance/cache/app` or `glance/cache/widget`.
  public static func cacheDirectory(_ writer: GlanceSnapshot.Writer) -> String {
    "\(root)/cache/\(writer.rawValue)"
  }

  /// `glance/cache/<writer>/<KEY>.json`, with the key's uppercase UUID as the stem.
  public static func cache(_ writer: GlanceSnapshot.Writer, server: GlanceServerKey) -> String {
    "\(cacheDirectory(writer))/\(server.description).json"
  }
}
