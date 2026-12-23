#if DEBUG
import Foundation

/// Recognises `pulse://debug/live-activity?scenario=<name>[&current=1]`. Debug only.
public enum DebugLiveActivityLink {
  /// The link's path.
  static let path = "/live-activity"
  private static let currentItem = URLQueryItem(name: "current", value: "1")

  /// What a valid link asks for.
  public struct Request: Sendable, Equatable {
    /// The `push-live-activity` payload fixture to apply.
    public let scenario: String
    /// Apply it as if just pushed, ignoring the fixture's own stale date, which has long passed.
    public let isCurrent: Bool
  }

  /// The request when `url` is exactly scheme `pulse` (case-insensitive), host `debug`, path `/live-activity`, with a
  /// `scenario` query item matching `^[a-z0-9-]{1,64}$`, optionally followed by `current=1`. `nil` for every other URL.
  public static func request(in url: URL) -> Request? {
    guard isDebugLink(url),
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
          let items = parts.queryItems, items.dropFirst().isEmpty || items.dropFirst() == [currentItem],
          let item = items.first, item.name == "scenario",
          let value = item.value, DebugLaunchArguments.isScenarioName(value)
    else { return nil }
    return Request(scenario: value, isCurrent: items.count == 2)
  }

  /// Whether `url` is a debug Live Activity link at all (scheme `pulse`, host `debug`, path `/live-activity`), valid
  /// or not.
  public static func isDebugLink(_ url: URL) -> Bool {
    guard url.scheme?.lowercased() == "pulse", url.host(percentEncoded: false)?.lowercased() == "debug",
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return false }
    return parts.path == path
  }
}
#endif
