import ConnectionStore
import Foundation

// MARK: - Route types

/// Who raised a route.
public enum RouteOrigin: Sendable, Hashable {
  /// A link, QR code or another app. Always asks before switching servers.
  case external
  /// Raised inside the app by a feature. `operatorInitiated` routes (a notification or widget tap) may switch
  /// without asking; the switch is always visible.
  case inApp(operatorInitiated: Bool)
}

extension RouteOrigin {
  /// `external` or `inApp`, for log fields.
  var logName: String {
    switch self {
    case .external: "external"
    case .inApp: "inApp"
    }
  }

  /// `true` only for `.inApp(operatorInitiated: true)`.
  var isOperatorInitiated: Bool {
    if case .inApp(operatorInitiated: true) = self { return true }
    return false
  }
}

/// A parsed `pulse://open/<path>` request, handed to a registered handler.
public struct RouteRequest: Sendable, Hashable {
  /// The path after `open/`, without leading or trailing slash (e.g. `alert`).
  public let path: String
  /// The resolved server (by `server=` or `url=`), or the active server when neither was given.
  public let server: ServerID
  /// Remaining query parameters, first occurrence winning, `server` and `url` removed.
  public let params: [String: String]
  public let origin: RouteOrigin

  /// Public so features can unit-test their handlers without a `Router`.
  public init(path: String, server: ServerID, params: [String: String], origin: RouteOrigin) {
    self.path = path
    self.server = server
    self.params = params
    self.origin = origin
  }
}

/// Where a handler wants the app to go.
public struct RouteDestination: Sendable, Hashable {
  public let section: AppSection
  /// Values pushed onto that section's `NavigationStack` path, in order. Each must be a `Hashable & Codable`
  /// value whose `navigationDestination` the section registered.
  public let path: [AnyRouteElement]

  public init(section: AppSection, path: [AnyRouteElement] = []) {
    self.section = section
    self.path = path
  }
}

/// A type-erased navigation path element.
/// `@unchecked Sendable` is sound because the initialiser only admits `Sendable` values.
public struct AnyRouteElement: @unchecked Sendable, Hashable {
  /// The wrapped value, for `NavigationPath.append`.
  public let base: AnyHashable

  public init<T: Hashable & Codable & Sendable>(_ value: T) {
    self.base = AnyHashable(value)
  }
}

/// Why a route could not be delivered. Each maps to a localised alert message.
public enum RouteError: Error, Sendable, Hashable {
  /// Not `pulse://open/…` or `pulse://connect…`, or the URL could not be parsed.
  case malformed
  /// No handler is registered for the path.
  case unknownPath(String)
  /// `server=`/`url=` named no saved server.
  case unknownServer
  /// No saved server exists yet (onboarding); the route is held, not failed.
  case notReady
  /// The handler rejected its parameters.
  case invalidParameters(String)
  /// The handler's target does not exist (for example, an unknown alert).
  case destinationNotFound
}

extension RouteError {
  /// The case name, for log fields. Carries no associated values (they may come from untrusted input).
  var caseName: String {
    switch self {
    case .malformed: "malformed"
    case .unknownPath: "unknownPath"
    case .unknownServer: "unknownServer"
    case .notReady: "notReady"
    case .invalidParameters: "invalidParameters"
    case .destinationNotFound: "destinationNotFound"
    }
  }
}

/// The app's five top-level sections. Named `AppSection` to avoid SwiftUI's `Section`.
public enum AppSection: String, Hashable, Sendable, CaseIterable, Codable {
  case overview, alerts, estate, timeline, settings

  /// `true` for every section except `settings`.
  public var isMonitoring: Bool { self != .settings }
}

// MARK: - Parser

/// Pure parser for the app's links. No store access, no I/O; never traps.
///
/// Grammar:
/// ```
/// connect-link = "pulse://connect" [ "?" query ]
/// app-route    = "pulse://open/" path [ "?" query ] [ "#" fragment ]
/// path         = segment *3( "/" segment )                ; 1–4 segments
/// segment      = lower-alpha *31( lower-alpha / DIGIT / "-" )
/// param        = name [ "=" value ]                       ; form-urlencoded: "+" is space
/// name         = lower-alpha *31( lower-alpha / DIGIT / "-" )
/// reserved     = "server" | "url"                         ; server selection, never passed to handlers
/// ```
enum RouteParser {
  /// Upper bound on an app-route URL, in UTF-8 bytes (untrusted input). Connect links are not bounded.
  static let maxAppRouteLength = 2048

  /// The most path segments an app route may have.
  static let maxSegments = 4

  /// The longest name or path segment.
  static let maxNameLength = 32

  /// The app's URL scheme.
  static let scheme = "pulse"

  /// Classifies and parses `url`. The first failing rule decides the error.
  static func parse(_ url: URL) -> Result<ParsedRoute, RouteError> {
    guard let scheme = url.scheme, scheme.lowercased() == Self.scheme else { return .failure(.malformed) }
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
      return .failure(.malformed)
    }
    let host = components.percentEncodedHost?.lowercased()
    if host == "connect" {
      // The contract's own validation (version, url, HTTPS, port, path) runs in `ConnectLink.parse`.
      return .success(.connect(url.absoluteString))
    }
    guard host == "open" else { return .failure(.malformed) }

    guard url.absoluteString.utf8.count <= maxAppRouteLength,
          components.port == nil,
          components.percentEncodedUser == nil,
          components.percentEncodedPassword == nil
    else { return .failure(.malformed) }

    guard let decodedPath = components.percentEncodedPath.removingPercentEncoding,
          let path = normalisePath(decodedPath)
    else { return .failure(.malformed) }

    var params = parseQuery(components.percentEncodedQuery)

    let selector: ServerSelector
    if let raw = params["server"] {
      guard let id = ServerID(raw) else { return .failure(.unknownServer) }
      selector = .id(id)
    } else if let raw = params["url"] {
      selector = .address(raw)
    } else {
      selector = .active
    }
    params["server"] = nil
    params["url"] = nil

    return .success(.open(ParsedAppRoute(path: path, selector: selector, params: params)))
  }

  /// Trims slashes, lower-cases, and validates against the path grammar. `nil` when invalid.
  static func normalisePath(_ raw: String) -> String? {
    var trimmed = Substring(raw)
    while trimmed.first == "/" { trimmed = trimmed.dropFirst() }
    while trimmed.last == "/" { trimmed = trimmed.dropLast() }
    let lowered = trimmed.lowercased()
    guard !lowered.isEmpty else { return nil }
    let segments = lowered.split(separator: "/", omittingEmptySubsequences: false)
    guard segments.count <= maxSegments, segments.allSatisfy({ isValidName(String($0)) }) else { return nil }
    return lowered
  }

  /// `true` when `name` matches `^[a-z][a-z0-9-]{0,31}$`. Hand-written byte checks keep this `Sendable`-safe.
  static func isValidName(_ name: String) -> Bool {
    let bytes = Array(name.utf8)
    guard let first = bytes.first, bytes.count <= maxNameLength, isLowerAlpha(first) else { return false }
    return bytes.allSatisfy { isLowerAlpha($0) || isDigit($0) || $0 == UInt8(ascii: "-") }
  }

  /// Splits a percent-encoded query into params. Pairs that fail decoding or have an invalid name are dropped;
  /// the first occurrence of a name wins.
  static func parseQuery(_ query: String?) -> [String: String] {
    guard let query, !query.isEmpty else { return [:] }
    var params: [String: String] = [:]
    for pair in query.split(separator: "&", omittingEmptySubsequences: true) {
      let rawName: Substring
      let rawValue: Substring
      if let equals = pair.firstIndex(of: "=") {
        rawName = pair[..<equals]
        rawValue = pair[pair.index(after: equals)...]
      } else {
        rawName = pair
        rawValue = ""
      }
      guard let name = formDecode(rawName), let value = formDecode(rawValue), isValidName(name) else { continue }
      if params[name] == nil { params[name] = value }
    }
    return params
  }

  private static func formDecode(_ raw: Substring) -> String? {
    raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding
  }

  private static func isLowerAlpha(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "a") && byte <= UInt8(ascii: "z") }
  private static func isDigit(_ byte: UInt8) -> Bool { byte >= UInt8(ascii: "0") && byte <= UInt8(ascii: "9") }
}

/// The parser's output.
enum ParsedRoute: Sendable, Equatable {
  /// A `pulse://connect` link, unvalidated; the raw string goes to `ConnectLink.parse`.
  case connect(String)
  /// A `pulse://open/…` route.
  case open(ParsedAppRoute)
}

/// A parsed app route, before server resolution.
struct ParsedAppRoute: Sendable, Equatable {
  /// Normalised path, e.g. `alert`.
  let path: String
  let selector: ServerSelector
  /// Params without `server` and `url`.
  let params: [String: String]
}

/// How the route names its server.
enum ServerSelector: Sendable, Equatable {
  /// `server=<ServerID>`.
  case id(ServerID)
  /// `url=<address>`, raw; normalised during resolution.
  case address(String)
  /// Neither: the active server.
  case active
}
