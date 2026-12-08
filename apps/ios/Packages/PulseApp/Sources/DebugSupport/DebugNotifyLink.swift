#if DEBUG
import Foundation

/// Recognises `pulse://debug/notify?scenario=<name>`. Debug only.
public enum DebugNotifyLink {
  /// The scenario when `url` is exactly scheme `pulse` (case-insensitive), host `debug`, path `/notify`, and one
  /// `scenario` query item matching `^[a-z0-9-]{1,64}$`. `nil` for every other URL.
  public static func scenario(in url: URL) -> String? {
    guard isDebugLink(url),
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.path == "/notify", parts.user == nil, parts.password == nil, parts.port == nil,
          parts.fragment == nil,
          let items = parts.queryItems, items.count == 1,
          let item = items.first, item.name == "scenario",
          let value = item.value, DebugLaunchArguments.isScenarioName(value)
    else { return nil }
    return value
  }

  /// Whether `url` is a debug link at all (scheme `pulse`, host `debug`), valid or not.
  public static func isDebugLink(_ url: URL) -> Bool {
    url.scheme?.lowercased() == "pulse" && url.host(percentEncoded: false)?.lowercased() == "debug"
  }
}
#endif
