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
  /// Acknowledge an alert (contract 1.2). Device client: `X-Pulse-Device` + `Idempotency-Key`.
  case acknowledge = "POST /api/mutations/acks"
  /// Remove an acknowledgement (contract 1.2).
  case removeAcknowledgement = "POST /api/mutations/acks/remove"
  /// Create a silence (contract 1.2).
  case createSilence = "POST /api/mutations/silences"
  /// Expire a silence (contract 1.2).
  case expireSilence = "POST /api/mutations/silences/expire"
  /// Follow an alert with a Live Activity (contract 1.2). `Authorization: Bearer`.
  case follow = "PUT /api/push/device/follows/:fingerprint"
  /// Stop following an alert (contract 1.2). `Authorization: Bearer`; 204.
  case unfollow = "DELETE /api/push/device/follows/:fingerprint"
}

extension ContractOperation {
  /// The largest request body this operation may send, in bytes. Checked by `PulseClient` before sending.
  /// - The four mutations: `MutationLimits.bodyBytes` (`CONTRACT_LIMITS.mutation.bodyBytes`).
  /// - Every other operation (push writes, follow; reads send no body): `PushLimits.requestBodyBytes`.
  ///
  /// `default` is deliberate: a new read never needs a body bound above the push bound.
  public var requestBodyLimit: Int {
    switch self {
    case .acknowledge, .removeAcknowledgement, .createSilence, .expireSilence: MutationLimits.bodyBytes
    default: PushLimits.requestBodyBytes
    }
  }

  /// True for the four phone mutation operations.
  public var isMutation: Bool {
    switch self {
    case .acknowledge, .removeAcknowledgement, .createSilence, .expireSilence: true
    default: false
    }
  }
}

/// The HTTP methods PulseKit sends. Writes exist for the push operations, the four phone mutations and the two
/// follow operations.
enum HTTPMethod: String, Sendable {
  case get = "GET", post = "POST", put = "PUT", delete = "DELETE"
}

/// How row 6 of the Classifier treats a 401 or 403.
enum AuthFailureProfile: Sendable, Equatable {
  /// Every 401/403 is `.nonPulse(.unauthorized)`: an auth proxy in front of a read route. The default.
  case nonPulse
  /// A 401/403 carrying a parseable JSON `ErrorEnvelope` is a Pulse refusal, `.server(…)`. Push routes only.
  case envelope
}

/// What a 2xx response must carry.
enum ExpectedMediaType: Sendable, Equatable {
  case json
  case eventStream
  /// No body: only a 204 succeeds (Classifier row 6b). `DELETE /api/push/device`.
  case none

  /// The media type a 2xx must have, compared after `Classifier.mediaType(of:)`. `nil` for `.none`.
  var successMediaType: String? {
    switch self {
    case .json: "application/json"
    case .eventStream: "text/event-stream"
    case .none: nil
    }
  }

  /// The `Accept` header value. `.none` asks for JSON, because its error bodies are JSON envelopes.
  var accept: String {
    switch self {
    case .json, .none: "application/json"
    case .eventStream: "text/event-stream"
    }
  }
}

/// The device credential, held for one request. `Equatable` so `Endpoint` stays `Equatable`; redacted in every
/// textual form, so a failing test or a stray print never shows it.
struct BearerAuthorization: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
                            CustomReflectable {
  /// The raw credential. Private.
  private let credential: String
  init(_ credential: DeviceCredential) { self.credential = credential.revealForAuthorization() }
  /// `Bearer <credential>`, the contract's bearer credential form.
  var headerValue: String { "Bearer " + credential }
  var description: String { "Bearer <redacted>" }
  var debugDescription: String { "Bearer <redacted>" }
  var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
}

/// The device credential for the `X-Pulse-Device` header, held for one request. Redacted in every textual form, like
/// `BearerAuthorization`. The only place the header name literal appears in PulseKit sources.
struct DeviceHeaderAuthorization: Sendable, Equatable, CustomStringConvertible, CustomDebugStringConvertible,
                                  CustomReflectable {
  /// `X-Pulse-Device`. Proxies forward it unchanged; they may consume `Authorization`.
  static let headerName = "X-Pulse-Device"
  /// The raw 43-character credential. Private.
  private let credential: String
  init(_ credential: DeviceCredential) { self.credential = credential.revealForAuthorization() }
  /// The header value: the bare credential, no scheme word.
  var headerValue: String { credential }
  var description: String { "X-Pulse-Device <redacted>" }
  var debugDescription: String { "X-Pulse-Device <redacted>" }
  var customMirror: Mirror { Mirror(self, children: [], displayStyle: .struct) }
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
  /// `.get` for every read; `.post`/`.put`/`.delete` only for the three push factories.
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
  /// The JSON request body, or `nil`. When present, `Content-Type: application/json` is sent. At most
  /// `operation.requestBodyLimit`; `PulseClient` checks this before sending.
  let body: Data?
  /// The device credential for `Authorization`, or `nil`. Never placed in `headers`.
  let authorization: BearerAuthorization?
  /// Row 6 behaviour. `.nonPulse` for every read.
  let authFailure: AuthFailureProfile
  /// The device credential for `X-Pulse-Device`, or nil. Never placed in `headers`. Set on the four mutations and,
  /// when the caller supplies a credential, on `GET /api/session`.
  let deviceHeader: DeviceHeaderAuthorization?

  /// Explicit memberwise init. The write parameters default, so the read factories compile unchanged.
  init(operation: ContractOperation, method: HTTPMethod, path: [PathSegment], query: [URLQueryItem],
       conditionalView: ViewKind?, timeout: Duration, expects: ExpectedMediaType, headers: [String: String],
       body: Data? = nil, authorization: BearerAuthorization? = nil, authFailure: AuthFailureProfile = .nonPulse,
       deviceHeader: DeviceHeaderAuthorization? = nil) {
    self.operation = operation
    self.method = method
    self.path = path
    self.query = query
    self.conditionalView = conditionalView
    self.timeout = timeout
    self.expects = expects
    self.headers = headers
    self.body = body
    self.authorization = authorization
    self.authFailure = authFailure
    self.deviceHeader = deviceHeader
  }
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
  private static let push: [PathSegment] = [.literal("api"), .literal("push")]

  /// `POST /api/push/pairings/redeem`. Authorised by the token in the body; no `Authorization` header.
  /// `authFailure: .envelope` so `403 PAIRING_REFUSED` is a `.server` refusal.
  static func pairingRedeem(body: Data) -> Endpoint {
    Endpoint(operation: .pairingRedeem, method: .post,
             path: push + [.literal("pairings"), .literal("redeem")], query: [],
             conditionalView: nil, timeout: Timing.pushWriteTimeout, expects: .json, headers: [:],
             body: body, authorization: nil, authFailure: .envelope)
  }

  /// `PUT /api/push/device` with `Authorization: Bearer <credential>`.
  static func deviceRegister(body: Data, credential: DeviceCredential) -> Endpoint {
    Endpoint(operation: .deviceRegister, method: .put, path: push + [.literal("device")], query: [],
             conditionalView: nil, timeout: Timing.pushWriteTimeout, expects: .json, headers: [:],
             body: body, authorization: BearerAuthorization(credential), authFailure: .envelope)
  }

  /// `DELETE /api/push/device`, no body, 204 only.
  static func deviceRemove(credential: DeviceCredential) -> Endpoint {
    Endpoint(operation: .deviceRemove, method: .delete, path: push + [.literal("device")], query: [],
             conditionalView: nil, timeout: Timing.pushWriteTimeout, expects: .none, headers: [:],
             body: nil, authorization: BearerAuthorization(credential), authFailure: .envelope)
  }
}

extension Endpoint {
  private static let mutations: [PathSegment] = [.literal("api"), .literal("mutations")]
  private static let follows: [PathSegment] =
    [.literal("api"), .literal("push"), .literal("device"), .literal("follows")]

  /// `Idempotency-Key` request header name (matched case-insensitively by the server). Not a secret.
  static let idempotencyKeyHeader = "Idempotency-Key"

  /// One of the four `POST /api/mutations/*` writes.
  /// - `authorization` is nil: the server ignores `Authorization` on these routes and a proxy may consume it.
  /// - `X-Pulse-Device` carries the credential; `Idempotency-Key` the operator action's key.
  /// - `authFailure: .envelope`: a 401/403 with a JSON `ErrorEnvelope` is a Pulse refusal; a 401/403 without one is
  ///   `.nonPulse(.unauthorized)` (a proxy refused the phone).
  /// - The timeout is clamped to at least `MutationLimits.minimumRequestTimeout` (a zero interval would mean 60 s).
  /// - Precondition (debug only): `operation.isMutation`.
  static func mutation(_ operation: ContractOperation, body: Data, key: IdempotencyKey,
                       credential: DeviceCredential, timeout: Duration) -> Endpoint {
    assert(operation.isMutation, "not a mutation operation")
    let tail: [PathSegment] = switch operation {
      case .acknowledge: [.literal("acks")]
      case .removeAcknowledgement: [.literal("acks"), .literal("remove")]
      case .createSilence: [.literal("silences")]
      default: [.literal("silences"), .literal("expire")]          // .expireSilence
    }
    return Endpoint(operation: operation, method: .post, path: mutations + tail, query: [],
                    conditionalView: nil, timeout: max(timeout, MutationLimits.minimumRequestTimeout),
                    expects: .json, headers: [idempotencyKeyHeader: key.rawValue],
                    body: body, authorization: nil, authFailure: .envelope,
                    deviceHeader: DeviceHeaderAuthorization(credential))
  }

  /// `PUT /api/push/device/follows/{fingerprint}` with `Authorization: Bearer`, like the device routes.
  static func follow(fingerprint: String, body: Data, credential: DeviceCredential) -> Endpoint {
    Endpoint(operation: .follow, method: .put, path: follows + [.parameter(fingerprint)], query: [],
             conditionalView: nil, timeout: Timing.pushWriteTimeout, expects: .json, headers: [:],
             body: body, authorization: BearerAuthorization(credential), authFailure: .envelope)
  }

  /// `DELETE /api/push/device/follows/{fingerprint}`; 204 only.
  static func unfollow(fingerprint: String, credential: DeviceCredential) -> Endpoint {
    Endpoint(operation: .unfollow, method: .delete, path: follows + [.parameter(fingerprint)], query: [],
             conditionalView: nil, timeout: Timing.pushWriteTimeout, expects: .none, headers: [:],
             body: nil, authorization: BearerAuthorization(credential), authFailure: .envelope)
  }

  /// `GET /api/session` with the announcement and, when given, `X-Pulse-Device`.
  /// `authFailure` stays `.nonPulse`: the session is a read, and the server never refuses it for a bad credential
  /// (it answers 200 with `device.recognised = false`). With `credential == nil` the endpoint equals
  /// `session(announcing:)` exactly.
  static func session(announcing requirement: ContractRequirement, credential: DeviceCredential?) -> Endpoint {
    let base = session(announcing: requirement)
    return Endpoint(operation: base.operation, method: base.method, path: base.path, query: base.query,
                    conditionalView: base.conditionalView, timeout: base.timeout, expects: base.expects,
                    headers: base.headers, deviceHeader: credential.map(DeviceHeaderAuthorization.init))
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
    r.setValue(expects.accept, forHTTPHeaderField: "Accept")
    for (name, value) in headers { r.setValue(value, forHTTPHeaderField: name) }
    if let ifNoneMatch, conditionalView != nil { r.setValue(ifNoneMatch, forHTTPHeaderField: "If-None-Match") }
    if let body {
      r.httpBody = body
      r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    }
    // Last, with setValue: exactly one Authorization header, whatever `headers` holds.
    if let authorization { r.setValue(authorization.headerValue, forHTTPHeaderField: "Authorization") }
    // Last, with setValue: exactly one X-Pulse-Device header, whatever `headers` holds.
    if let deviceHeader { r.setValue(deviceHeader.headerValue, forHTTPHeaderField: DeviceHeaderAuthorization.headerName) }
    return r
  }
}
