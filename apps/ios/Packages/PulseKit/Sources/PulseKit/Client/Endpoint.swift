import Foundation

/// Every operation key PulseKit models, spelled exactly as `contract/index.json` `operation`.
public enum ContractOperation: String, CaseIterable, Sendable {
  case session = "GET /api/session"
  case overview = "GET /api/overview"
  case alerts = "GET /api/alerts"
  case estate = "GET /api/estate"
  case timeline = "GET /api/timeline"
  case estateHistory = "GET /api/history/estate/:queryId"
  case targetHistory = "GET /api/history/target/:drilldownId/:queryId"
  case alertHistory = "GET /api/history/alerts"
  case checkHistory = "GET /api/history/checks/:endpoint"
  case events = "SSE /api/events"
  /// Error fixtures not tied to one operation.
  case anyAPI = "GET /api/*"
  case handshake = "handshake"
  case connectLink = "connect-link"
  /// Redeem a pairing token (contract 1.1).
  case pairingRedeem = "POST /api/push/pairings/redeem"
  /// Register or refresh this device.
  case deviceRegister = "PUT /api/push/device"
  /// Remove this device.
  case deviceRemove = "DELETE /api/push/device"
}

/// The HTTP methods this feature uses. Only reads exist today.
enum HTTPMethod: String, Sendable { case get = "GET" }

/// The media type a 2xx response must carry.
enum ExpectedMediaType: String, Sendable {
  case json = "application/json"
  case eventStream = "text/event-stream"
}

/// One path segment: a fixed literal, or a parameter value that is percent-encoded when the URL is built.
enum PathSegment: Sendable, Equatable {
  case literal(String)
  case parameter(String)
}

/// A complete description of one contract request. Pure value; building a URL never touches the network.
struct Endpoint: Sendable, Equatable {
  /// The contract operation key. Used for logging and `DecodingDiagnostics`.
  let operation: ContractOperation
  /// Always `.get` in this feature.
  let method: HTTPMethod
  /// Path below the base URL, e.g. `[.literal("api"), .literal("history"), .literal("checks"), .parameter(name)]`.
  let path: [PathSegment]
  /// Query items in order. Only `range` is ever used (history accepts no other key).
  let query: [URLQueryItem]
  /// The view whose ETag is sent and stored, or `nil` for a never-conditional request (session, history, events).
  let conditionalView: ViewKind?
  /// The per-request idle timeout.
  let timeout: Duration
  /// The media type a 2xx must carry.
  let expects: ExpectedMediaType
  /// Extra request headers (announcement on session; `Last-Event-ID` on events). Set with `setValue`, so each
  /// appears exactly once.
  let headers: [String: String]
}

extension Endpoint {
  private static let api: [PathSegment] = [.literal("api")]
  private static let history: [PathSegment] = api + [.literal("history")]

  /// `GET /api/session` with the client announcement.
  static func session(announcing requirement: ContractRequirement) -> Endpoint {
    Endpoint(operation: .session, method: .get, path: api + [.literal("session")], query: [],
             conditionalView: nil, timeout: Timing.sessionTimeout, expects: .json,
             headers: [ClientAnnouncement.clientHeader: ClientAnnouncement.clientName,
                       ClientAnnouncement.contractHeader: requirement.headerValue])
  }

  /// One of the four current views, conditional on its own cache entry.
  static func view(_ view: ViewKind) -> Endpoint {
    let operation: ContractOperation = switch view {
      case .overview: .overview
      case .alerts: .alerts
      case .estate: .estate
      case .timeline: .timeline
    }
    return Endpoint(operation: operation, method: .get, path: api + [.literal(view.rawValue)], query: [],
                    conditionalView: view, timeout: Timing.readTimeout, expects: .json, headers: [:])
  }

  /// `GET /api/history/estate/{queryId}[?range=]`.
  static func estateHistory(_ query: OpenEnum<EstateQueryID>, range: RangeID?) -> Endpoint {
    historyEndpoint(.estateHistory, history + [.literal("estate"), .parameter(query.rawValue)], range)
  }

  /// `GET /api/history/target/{drilldownId}/{queryId}[?range=]`.
  static func targetHistory(drilldownID: String, query: OpenEnum<TargetQueryID>, range: RangeID?) -> Endpoint {
    historyEndpoint(.targetHistory,
                    history + [.literal("target"), .parameter(drilldownID), .parameter(query.rawValue)], range)
  }

  /// `GET /api/history/alerts[?range=]`.
  static func alertHistory(range: RangeID?) -> Endpoint {
    historyEndpoint(.alertHistory, history + [.literal("alerts")], range)
  }

  /// `GET /api/history/checks/{endpoint}[?range=]`.
  static func checkHistory(endpoint: String, range: RangeID?) -> Endpoint {
    historyEndpoint(.checkHistory, history + [.literal("checks"), .parameter(endpoint)], range)
  }

  /// `GET /api/events` for `EventStream`. Timeout is `Timing.streamIdle`; `EventStream` enforces the connect bound.
  static func events(lastEventID: String?) -> Endpoint {
    Endpoint(operation: .events, method: .get, path: api + [.literal("events")], query: [],
             conditionalView: nil, timeout: Timing.streamIdle, expects: .eventStream,
             headers: lastEventID.map { ["Last-Event-ID": $0] } ?? [:])
  }

  /// History is never conditional.
  private static func historyEndpoint(_ op: ContractOperation, _ path: [PathSegment], _ range: RangeID?) -> Endpoint {
    Endpoint(operation: op, method: .get, path: path,
             query: range.map { [URLQueryItem(name: "range", value: $0.rawValue)] } ?? [],
             conditionalView: nil, timeout: Timing.readTimeout, expects: .json, headers: [:])
  }
}

extension Endpoint {
  /// RFC 3986 unreserved characters, ASCII only. (`CharacterSet.alphanumerics` is not used: it includes non-ASCII
  /// letters.)
  static let unreserved = CharacterSet(
    charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

  /// Percent-encodes one path parameter or query component, UTF-8, upper-case hex. `web/api` → `web%2Fapi`;
  /// `a%2Fb` (already containing a percent) → `a%252Fb`, because callers pass raw, unencoded ids.
  static func encodeComponent(_ raw: String) -> String {
    raw.addingPercentEncoding(withAllowedCharacters: unreserved) ?? ""
  }

  /// The absolute request URL below `base`. Drops any query or fragment on `base` and any trailing slash, then
  /// appends `/segment…` and `?name=value&…`. Returns `nil` only if `base` cannot be decomposed.
  ///
  /// The URL is assembled as a string and parsed once, so an encoded `%2F` stays intact.
  func url(relativeTo base: URL) -> URL? {
    guard var parts = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
    parts.query = nil
    parts.fragment = nil
    guard var string = parts.string else { return nil }
    while string.hasSuffix("/") { string.removeLast() }
    for segment in path {
      switch segment {
      case .literal(let s): string += "/" + s
      case .parameter(let s): string += "/" + Self.encodeComponent(s)
      }
    }
    if !query.isEmpty {
      string += "?" + query
        .map { Self.encodeComponent($0.name) + "=" + Self.encodeComponent($0.value ?? "") }
        .joined(separator: "&")
    }
    return URL(string: string)
  }

  /// The `URLRequest` for this endpoint, or `nil` when the URL cannot be built.
  /// - Parameter ifNoneMatch: The stored ETag to send, or `nil` for an unconditional request. Ignored for an
  ///   endpoint that is never conditional.
  func urlRequest(baseURL: URL, ifNoneMatch: String?) -> URLRequest? {
    guard let url = url(relativeTo: baseURL) else { return nil }
    var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout.timeInterval)
    r.httpMethod = method.rawValue
    r.httpShouldHandleCookies = false
    r.setValue(expects.rawValue, forHTTPHeaderField: "Accept")
    for (name, value) in headers { r.setValue(value, forHTTPHeaderField: name) }
    if let ifNoneMatch, conditionalView != nil { r.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match") }
    return r
  }
}
