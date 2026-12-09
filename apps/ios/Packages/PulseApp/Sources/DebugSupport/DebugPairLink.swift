#if DEBUG
import Foundation

/// Recognises `pulse://debug/pair?server=<index>&pair=<token>`. Debug only.
///
/// UI tests use it to hand a pairing token for an already-saved server to the pairing flow, because a connect link
/// to a loopback, plain-HTTP mock is refused by link validation (which is the same in Debug and Release). The link
/// never touches link validation: the app passes the token to the broker's Debug-only entry point.
public enum DebugPairLink {
  /// A parsed pair link: the saved-server index and the token.
  public struct Request: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible {
    /// Index into the saved-server list, in saved order.
    public let serverIndex: Int
    /// The pairing token, unvalidated beyond its character set (the pairing flow checks the pattern).
    public let token: String

    public var description: String { "DebugPairLink.Request(serverIndex: \(serverIndex), token: <redacted>)" }
    public var debugDescription: String { description }
  }

  /// The request when `url` is exactly scheme `pulse` (case-insensitive), host `debug`, path `/pair`, and the two
  /// query items `server` (a decimal index in 0...99) and `pair` (`[A-Za-z0-9_-]{1,128}`), each once. `nil` for every
  /// other URL.
  public static func request(in url: URL) -> Request? {
    guard isPairLink(url),
          let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
          parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
          let items = parts.queryItems, items.count == 2,
          Set(items.map(\.name)) == ["server", "pair"],
          let rawIndex = items.first(where: { $0.name == "server" })?.value,
          rawIndex.count <= 2, rawIndex.allSatisfy(\.isASCII), rawIndex.allSatisfy(\.isNumber),
          let index = Int(rawIndex),
          let token = items.first(where: { $0.name == "pair" })?.value,
          isTokenShape(token)
    else { return nil }
    return Request(serverIndex: index, token: token)
  }

  /// Whether `url` is a pair debug link at all (scheme `pulse`, host `debug`, path `/pair`), valid or not.
  public static func isPairLink(_ url: URL) -> Bool {
    DebugNotifyLink.isDebugLink(url) && url.path(percentEncoded: false) == "/pair"
  }

  static func isTokenShape(_ token: String) -> Bool {
    (1...128).contains(token.unicodeScalars.count) && token.unicodeScalars.allSatisfy { scalar in
      ("a"..."z").contains(scalar) || ("A"..."Z").contains(scalar) || ("0"..."9").contains(scalar)
        || scalar == "-" || scalar == "_"
    }
  }
}
#endif
