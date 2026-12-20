import Foundation
import PulseKit

/// A matched route. Path parameters are percent-decoded; `range` is the raw query value.
enum MockRoute: Sendable, Hashable {
  case session, overview, alerts, estate, timeline
  case estateHistory(queryID: String, range: String?)
  case targetHistory(drilldownID: String, queryID: String, range: String?)
  case alertHistory(range: String?)
  case checkHistory(endpoint: String, range: String?)
  case events
  /// `POST /api/push/pairings/redeem`.
  case pairingRedeem
  /// `PUT /api/push/device`.
  case deviceRegister
  /// `DELETE /api/push/device`.
  case deviceRemove
  /// `POST /api/mutations/acks`.
  case mutationAck
  /// `POST /api/mutations/acks/remove`.
  case mutationAckRemove
  /// `POST /api/mutations/silences`.
  case mutationSilence
  /// `POST /api/mutations/silences/expire`.
  case mutationSilenceExpire
  /// `PUT /api/push/device/follows/:fingerprint`; `fingerprint` is percent-decoded.
  case follow(fingerprint: String)
  /// `DELETE /api/push/device/follows/:fingerprint`; `fingerprint` is percent-decoded.
  case unfollow(fingerprint: String)

  /// The `ContractOperation` whose fixtures this route serves.
  var operation: ContractOperation {
    switch self {
    case .session: .session
    case .overview: .overview
    case .alerts: .alerts
    case .estate: .estate
    case .timeline: .timeline
    case .estateHistory: .estateHistory
    case .targetHistory: .targetHistory
    case .alertHistory: .alertHistory
    case .checkHistory: .checkHistory
    case .events: .events
    case .pairingRedeem: .pairingRedeem
    case .deviceRegister: .deviceRegister
    case .deviceRemove: .deviceRemove
    case .mutationAck: .acknowledge
    case .mutationAckRemove: .removeAcknowledgement
    case .mutationSilence: .createSilence
    case .mutationSilenceExpire: .expireSilence
    case .follow: .follow
    case .unfollow: .unfollow
    }
  }

  /// Whether this is a push route (device writes and follows, answered by `PushRouter`).
  var isPush: Bool {
    switch self {
    case .pairingRedeem, .deviceRegister, .deviceRemove, .follow, .unfollow: true
    default: false
    }
  }

  /// Whether this is one of the four mutation routes (answered by `MutationRouter`).
  var isMutation: Bool {
    switch self {
    case .mutationAck, .mutationAckRemove, .mutationSilence, .mutationSilenceExpire: true
    default: false
    }
  }

  /// The current view this route reads, or `nil`.
  var view: ViewKind? {
    switch self {
    case .overview: .overview
    case .alerts: .alerts
    case .estate: .estate
    case .timeline: .timeline
    default: nil
    }
  }

  var isHistory: Bool {
    switch self {
    case .estateHistory, .targetHistory, .alertHistory, .checkHistory: true
    default: false
    }
  }
}

enum RouteRejection: Error, Sendable, Equatable {
  /// → 404 `errors/api-not-found`.
  case unknownPath
  /// → 400 `<group>/error-invalid-request`.
  case invalidParameter(ContractOperation)
  /// → 400 `<group>/error-invalid-request`.
  case invalidQuery(ContractOperation)
  /// → 404 `<group>/error-query-not-found`.
  case unknownQueryID(ContractOperation)
  /// A push or mutation path with a method it does not serve → 405 `METHOD_NOT_ALLOWED` envelope with
  /// `Allow: <allow>`. `operation` is `nil` for the device and follows paths (a wrong method on them names no single
  /// operation).
  case pushMethodNotAllowed(allow: String, operation: ContractOperation?)

  /// The operation the request was addressed to, or `nil` for an unrouted path.
  var operation: ContractOperation? {
    switch self {
    case .unknownPath: nil
    case .invalidParameter(let op), .invalidQuery(let op), .unknownQueryID(let op): op
    case .pushMethodNotAllowed(_, let op): op
    }
  }
}

enum MockReply: Sendable {
  case response(HTTPResponse)
  /// Start an SSE stream: headers, then these prelude chunks. `heartbeats` is false under `.silent`.
  case stream(prelude: [Data], heartbeats: Bool)
  /// Send nothing. Close the connection after `duration`, or earlier if the client closes it. Recorded with status 0
  /// ("no response").
  case hold(Duration)
  /// Send `response` after `delay`, on the server queue. Recorded with the response's status.
  case delayed(HTTPResponse, Duration)

  /// The status recorded for the request (`200` for a stream, `0` for a hold).
  var status: Int {
    switch self {
    case .response(let response), .delayed(let response, _): response.status
    case .stream: 200
    case .hold: 0
    }
  }
}

enum MockRouter {
  /// The fixed `.nonPulse` page (there is no HTML fixture in the contract).
  static let nonPulseBody = Data(
    "<!doctype html><html><head><title>Sign in</title></head><body><p>Sign in to continue.</p></body></html>".utf8)

  static let jsonContentType = "application/json; charset=utf-8"

  /// Maximum history query length in bytes.
  static let maxQueryBytes = 2048
  /// Maximum decoded path-parameter length in UTF-8 bytes.
  static let maxParameterBytes = 512

  /// Matches a request target. Splits `rawPath` on literal `/` **before** decoding, so `%2F` stays inside one
  /// parameter (a drilldown id or check endpoint may contain an encoded slash).
  static func match(_ request: HTTPRequest) -> Result<MockRoute, RouteRejection> {
    let segments = request.rawPath.split(separator: "/", omittingEmptySubsequences: false).dropFirst()
    guard request.rawPath.hasPrefix("/"), segments.first == "api" else { return .failure(.unknownPath) }
    let rest = Array(segments.dropFirst())
    switch rest.count {
    case 1:
      switch rest[0] {
      case "session": return .success(.session)
      case "overview": return .success(.overview)
      case "alerts": return .success(.alerts)
      case "estate": return .success(.estate)
      case "timeline": return .success(.timeline)
      case "events": return .success(.events)
      default: return .failure(.unknownPath)
      }
    case 3 where rest[0] == "push" && rest[1] == "pairings" && rest[2] == "redeem":
      return request.method == "POST"
        ? .success(.pairingRedeem)
        : .failure(.pushMethodNotAllowed(allow: "POST", operation: .pairingRedeem))
    case 3 where rest[0] == "mutations":
      switch (rest[1], rest[2]) {
      case ("acks", "remove"): return mutation(request, .mutationAckRemove)
      case ("silences", "expire"): return mutation(request, .mutationSilenceExpire)
      default: return .failure(.unknownPath)
      }
    case 2 where rest[0] == "mutations":
      switch rest[1] {
      case "acks": return mutation(request, .mutationAck)
      case "silences": return mutation(request, .mutationSilence)
      default: return .failure(.unknownPath)
      }
    case 4 where rest[0] == "push" && rest[1] == "device" && rest[2] == "follows":
      let method = request.method
      guard method == "PUT" || method == "DELETE" else {
        return .failure(.pushMethodNotAllowed(allow: "PUT, DELETE", operation: nil))
      }
      let op: ContractOperation = method == "PUT" ? .follow : .unfollow
      guard let fingerprint = decodeParameter(rest[3]) else { return .failure(.invalidParameter(op)) }
      return .success(method == "PUT" ? .follow(fingerprint: fingerprint) : .unfollow(fingerprint: fingerprint))
    case 2 where rest[0] == "push" && rest[1] == "device":
      switch request.method {
      case "PUT": return .success(.deviceRegister)
      case "DELETE": return .success(.deviceRemove)
      default: return .failure(.pushMethodNotAllowed(allow: "PUT, DELETE", operation: nil))
      }
    case 2 where rest[0] == "history" && rest[1] == "alerts":
      return historyRange(request, .alertHistory).map { .alertHistory(range: $0) }
    case 3 where rest[0] == "history" && rest[1] == "estate":
      let op = ContractOperation.estateHistory
      guard let queryID = decodeParameter(rest[2]) else { return .failure(.invalidParameter(op)) }
      return historyRange(request, op).flatMap { range in
        EstateQueryID(rawValue: queryID) == nil
          ? .failure(.unknownQueryID(op)) : .success(.estateHistory(queryID: queryID, range: range))
      }
    case 3 where rest[0] == "history" && rest[1] == "checks":
      let op = ContractOperation.checkHistory
      guard let endpoint = decodeParameter(rest[2]) else { return .failure(.invalidParameter(op)) }
      return historyRange(request, op).map { .checkHistory(endpoint: endpoint, range: $0) }
    case 4 where rest[0] == "history" && rest[1] == "target":
      let op = ContractOperation.targetHistory
      guard let drilldownID = decodeParameter(rest[2]), let queryID = decodeParameter(rest[3]) else {
        return .failure(.invalidParameter(op))
      }
      return historyRange(request, op).flatMap { range in
        TargetQueryID(rawValue: queryID) == nil
          ? .failure(.unknownQueryID(op))
          : .success(.targetHistory(drilldownID: drilldownID, queryID: queryID, range: range))
      }
    default:
      return .failure(.unknownPath)
    }
  }

  /// A mutation path: `POST` hits the route; any other method is a 405 with `Allow: POST`.
  private static func mutation(_ request: HTTPRequest, _ route: MockRoute) -> Result<MockRoute, RouteRejection> {
    request.method == "POST"
      ? .success(route) : .failure(.pushMethodNotAllowed(allow: "POST", operation: route.operation))
  }

  /// A percent-decoded path parameter: 1–512 UTF-8 bytes, no control character. `nil` when invalid.
  static func decodeParameter(_ raw: Substring) -> String? {
    guard let decoded = String(raw).removingPercentEncoding,
          (1...maxParameterBytes).contains(decoded.utf8.count),
          !decoded.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
    else { return nil }
    return decoded
  }

  /// A history query: at most 2048 bytes, no repeated key, only `range`, whose value is a `RangeID`.
  static func historyRange(_ request: HTTPRequest, _ op: ContractOperation) -> Result<String?, RouteRejection> {
    guard let query = request.rawQuery else { return .success(nil) }
    guard query.utf8.count <= maxQueryBytes else { return .failure(.invalidQuery(op)) }
    var range: String?
    var seen: Set<String> = []
    for pair in query.split(separator: "&") {
      let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
      let key = String(parts[0]).removingPercentEncoding ?? String(parts[0])
      guard seen.insert(key).inserted, key == "range" else { return .failure(.invalidQuery(op)) }
      let raw = parts.count > 1 ? String(parts[1]) : ""
      guard RangeID(rawValue: raw.removingPercentEncoding ?? raw) != nil else { return .failure(.invalidQuery(op)) }
      range = raw
    }
    return .success(range)
  }

  /// The full reply for a request under a condition. Pure: no I/O, no locks.
  static func reply(
    to request: HTTPRequest,
    route: Result<MockRoute, RouteRejection>,
    condition: MockCondition,
    fixtures: MockFixtureSet,
    playback: SSEPlayback,
    ticks: TickState,
    selection: MockSelection = .none,
    push: PushSwitches = PushSwitches(capability: false, revoked: false),
    pushHold: Duration = MockServer.Configuration.defaultPushHold
  ) -> MockReply {
    var writes = WriteSwitches()
    return reply(
      to: request, route: route, condition: condition, fixtures: fixtures, playback: playback, ticks: ticks,
      selection: selection, push: push, pushHold: pushHold, writes: &writes)
  }

  /// The full reply for a request under a condition. Pure apart from `writes`: a mutation route advances its
  /// sequence and stores its replayable response there. No I/O, no locks.
  static func reply(
    to request: HTTPRequest,
    route: Result<MockRoute, RouteRejection>,
    condition: MockCondition,
    fixtures: MockFixtureSet,
    playback: SSEPlayback,
    ticks: TickState,
    selection: MockSelection = .none,
    push: PushSwitches = PushSwitches(capability: false, revoked: false),
    pushHold: Duration = MockServer.Configuration.defaultPushHold,
    writes: inout WriteSwitches,
    now: Date = .now
  ) -> MockReply {
    // Push and mutation paths dispatch on method in `match`; every other path keeps the GET-only answer.
    let isPushPath: Bool = switch route {
      case .success(let matched): matched.isPush
      case .failure(.pushMethodNotAllowed): true
      case .failure(.invalidParameter(.follow)), .failure(.invalidParameter(.unfollow)): true
      default: false
    }
    let isMutationPath: Bool = if case .success(let matched) = route { matched.isMutation } else { false }
    guard isPushPath || isMutationPath || request.method == "GET" else {
      return .response(HTTPResponse(status: 405, headers: [("Allow", "GET")], body: Data()))
    }
    let condition = condition.effective
    if condition == .nonPulse {
      return .response(HTTPResponse(
        status: 200,
        headers: [("Content-Type", "text/html; charset=utf-8"), ("Cache-Control", "no-store")],
        body: nonPulseBody))
    }
    if case .success(let matched) = route, matched.isMutation {
      return MutationRouter.reply(
        to: request, route: matched, writes: &writes, push: push, fixtures: fixtures, selection: selection,
        hold: pushHold, now: now)
    }
    if isPushPath {
      return PushRouter.reply(
        to: request, route: route, push: push, fixtures: fixtures, selection: selection, hold: pushHold,
        follows: &writes.follows)
    }

    let matched: MockRoute
    switch route {
    case .success(let found): matched = found
    case .failure(.unknownPath): return error(fixtures.apiNotFound)
    case .failure(.invalidParameter(let op)), .failure(.invalidQuery(let op)):
      return error(fixtures.invalidRequest[op] ?? fixtures.apiNotFound)
    case .failure(.unknownQueryID(let op)):
      return error(fixtures.queryNotFound[op] ?? fixtures.apiNotFound)
    case .failure(.pushMethodNotAllowed):
      return error(fixtures.push.methodNotAllowed)
    }

    let route = matched
    switch route {
    case .events:
      let prelude = playback.prelude(
        lastEventID: request.headers["last-event-id"], ticks: ticks, condition: condition)
      return .stream(prelude: prelude, heartbeats: condition.sendsHeartbeats)

    case .session:
      let body: Data
      switch condition {
      case .incompatible(.serverTooOld): body = fixtures.serverTooOldSession
      case .incompatible(.clientTooOld): body = fixtures.clientTooOldSession
      default:
        body = MockSession.body(
          request: request, push: push, mode: writes.mode, fixtures: fixtures,
          deviceBlockOmitted: writes.deviceBlockOmitted, sessionDenial: writes.sessionDenial)
      }
      return .response(HTTPResponse(
        status: 200,
        headers: [("Content-Type", jsonContentType), ("Cache-Control", "private, no-store")],
        body: body))

    case _ where route.isHistory:
      if condition == .unhealthy, let failure = fixtures.bundleError[route.operation] { return error(failure) }
      if let chosen = selection.resolve(route) { return serve(chosen, request: request, view: nil, ticks: ticks) }
      let body = fixtures.typical[route.operation] ?? fixtures.apiNotFound
      return .response(HTTPResponse(
        status: body.status,
        headers: [("Content-Type", jsonContentType), ("Cache-Control", "private, no-cache")],
        body: body.data))

    default:
      guard let view = route.view, let body = fixtures.typical[route.operation] else {
        return error(fixtures.apiNotFound)
      }
      if condition == .unhealthy, let failure = fixtures.bundleError[route.operation] { return error(failure) }
      if condition == .notReady {
        if let failure = fixtures.notReady[route.operation] { return error(failure) }
        return .response(HTTPResponse(
          status: body.status,
          headers: [("Content-Type", jsonContentType), ("Cache-Control", "private, no-cache")],
          body: body.data))
      }
      if let chosen = selection.resolve(route) { return serve(chosen, request: request, view: view, ticks: ticks) }
      return viewResponse(status: body.status, data: body.data, request: request, view: view, ticks: ticks)
    }
  }

  /// A view body with its ETag and caching headers; a matching `If-None-Match` gets 304.
  private static func viewResponse(
    status: Int, data: Data, request: HTTPRequest, view: ViewKind, ticks: TickState
  ) -> MockReply {
    let tag = etag(body: data, view: view, ticks: ticks)
    let caching = [("Cache-Control", "private, no-cache"), ("Vary", "Accept-Encoding")]
    if let inm = request.headers["if-none-match"], matches(ifNoneMatch: inm, etag: tag) {
      return .response(HTTPResponse(status: 304, headers: [("ETag", tag)] + caching, body: Data()))
    }
    return .response(HTTPResponse(
      status: status, headers: [("Content-Type", jsonContentType), ("ETag", tag)] + caching, body: data))
  }

  /// Serves a selected fixture or an override. `view` is `nil` for history, which has no ETag.
  private static func serve(
    _ chosen: MockSelection.Resolved, request: HTTPRequest, view: ViewKind?, ticks: TickState
  ) -> MockReply {
    let status: Int
    let data: Data
    switch chosen {
    case .override(let body):
      (status, data) = (200, body)
    case .selected(let selected) where !(200...299).contains(selected.body.status):
      var headers = [("Content-Type", jsonContentType), ("Cache-Control", "no-store")]
      if selected.scenario == overloadedScenario { headers.append(("Retry-After", "1")) }
      return .response(HTTPResponse(status: selected.body.status, headers: headers, body: selected.body.data))
    case .selected(let selected):
      (status, data) = (selected.body.status, selected.body.data)
    }
    if let view { return viewResponse(status: status, data: data, request: request, view: view, ticks: ticks) }
    return .response(HTTPResponse(
      status: status,
      headers: [("Content-Type", jsonContentType), ("Cache-Control", "private, no-cache")],
      body: data))
  }

  /// The one scenario served with `Retry-After: 1` (the contract marks only `HISTORY_OVERLOADED` with it).
  static let overloadedScenario = "error-history-overloaded"

  private static func error(_ body: MockFixtureSet.Body) -> MockReply {
    .response(HTTPResponse(
      status: body.status,
      headers: [("Content-Type", jsonContentType), ("Cache-Control", "no-store")],
      body: body.data))
  }

  /// Weak comparison: split on `,`, trim, strip a leading `W/`. `*` matches anything.
  static func matches(ifNoneMatch header: String, etag: String) -> Bool {
    header.split(separator: ",").contains { candidate in
      var tag = candidate.trimmingCharacters(in: .whitespaces)
      if tag == "*" { return true }
      if tag.hasPrefix("W/") { tag.removeFirst(2) }
      return tag == etag
    }
  }
}

/// A strong ETag derived from the body and the view's identity in the current tick, so a tick that changes a view's
/// identity also changes its ETag: `"\"" + hex(fnv1a64(body)) + "-" + identity.suffix(12) + "\""`.
func etag(body: Data, view: ViewKind, ticks: TickState) -> String {
  let identity = ticks.current.identities[view.rawValue] ?? "none"
  return "\"" + hex16(fnv1a64(body)) + "-" + identity.suffix(12) + "\""
}

/// The per-operation choices in force when a request is served. Pure value; `.none` serves the defaults.
struct MockSelection: Sendable, Hashable {
  var selections: [MockOperation: ServerState.SelectedBody] = [:]
  var overrides: [MockOperation: Data] = [:]
  static let none = MockSelection()

  enum Resolved: Sendable, Hashable {
    case override(Data)
    case selected(ServerState.SelectedBody)
  }

  /// For each key in `MockOperation.keys(for: route)`, most specific first: the override if present, else the
  /// selection if present. `nil` means serve the default.
  func resolve(_ route: MockRoute) -> Resolved? {
    for key in MockOperation.keys(for: route) {
      if let body = overrides[key] { return .override(body) }
      if let selected = selections[key] { return .selected(selected) }
    }
    return nil
  }
}
