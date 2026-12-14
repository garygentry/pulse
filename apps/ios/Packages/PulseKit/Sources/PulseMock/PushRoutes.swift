import CoreFoundation
import Foundation
import PulseKit

/// The two runtime push switches, read under the server lock together with the condition.
struct PushSwitches: Sendable, Hashable {
  /// The server advertises and serves push. Off: every push route answers 405 `METHOD_NOT_ALLOWED`.
  var capability: Bool
  /// The device credential is revoked. On: `PUT` and `DELETE /api/push/device` answer 401.
  var revoked: Bool
}

/// The synthesized push scenarios: built at start, never read from `contract/index.json`.
enum PushScenario: String, CaseIterable, Sendable {
  case pushNotConfigured = "push-not-configured"
  case deviceRemoved = "device-removed"
  case timeout
  case registeredUnknownEnvironment = "registered-unknown-environment"
  case serverError = "server-error"

  /// Whether `operation` accepts this synthesized scenario.
  func applies(to operation: MockOperation) -> Bool {
    switch (self, operation) {
    case (.pushNotConfigured, _): operation.isPush
    case (.timeout, _), (.serverError, _): operation.isPush || operation.isMutation
    case (.deviceRemoved, .deviceRemove): true
    case (.registeredUnknownEnvironment, .deviceRegister): true
    default: false
    }
  }

  /// The `PUT /api/push/device` error scenarios `deviceRemove` borrows (no DELETE fixture exists; same path, same
  /// envelopes).
  static let borrowedByRemove: Set<String> = ["unauthorized", "push-unavailable"]

  /// The value served for `environment` by `registered-unknown-environment`. Not a `PushEnvironment` raw value.
  static let unknownEnvironment = "unrecognised-environment"
}

/// Answers the push routes (device writes and follows). Pure, like `MockRouter.reply`: no I/O and no locks.
///
/// Order of checks, the first that applies answers: wrong method (405) → capability off (405) → `PUT`/`DELETE`
/// with a missing, repeated or malformed bearer (401) → revoked (401) → `POST`/`PUT` with a non-JSON content type
/// or body (400) → override → `timeout` selection (hold) → other selection → default (redeem 201, register 200
/// echoing the request, remove 204).
enum PushRouter {
  /// `Retry-After` value sent with `rate-limited` (the contract marks RATE_LIMITED with Retry-After).
  static let rateLimitedRetryAfter = "60"
  /// The scenario served with `Retry-After`.
  static let rateLimitedScenario = "rate-limited"
  /// Every push response carries this `Cache-Control`.
  static let cacheControl = "private, no-store"

  static func reply(
    to request: HTTPRequest,
    route: Result<MockRoute, RouteRejection>,
    push switches: PushSwitches,
    fixtures: MockFixtureSet,
    selection: MockSelection,
    hold: Duration
  ) -> MockReply {
    let push = fixtures.push
    if case .failure(.pushMethodNotAllowed(let allow, _)) = route {
      return json(push.methodNotAllowed, extra: [("Allow", allow)])
    }
    // An undecodable follows fingerprint names no alert.
    if case .failure(.invalidParameter) = route { return json(fixtures.apiNotFound) }
    guard case .success(let route) = route, route.isPush, let operation = MockOperation.keys(for: route).first else {
      return json(push.methodNotAllowed)
    }
    guard switches.capability else { return json(push.methodNotAllowed) }

    if route != .pairingRedeem {
      guard isWellFormedBearer(request.headers.values("authorization")) else { return json(push.unauthorized) }
      if switches.revoked { return json(push.unauthorized) }
    }
    // Follow behaviour is not modelled yet: an authorised follow call answers 404 `API_NOT_FOUND`.
    if case .follow = route { return json(fixtures.apiNotFound) }
    if case .unfollow = route { return json(fixtures.apiNotFound) }
    if route != .deviceRemove {
      guard isJSONContentType(request.headers.values("content-type")), isJSONObject(request.body) else {
        return json(push.invalidRequest[operation] ?? push.methodNotAllowed)
      }
    }

    switch selection.resolve(route) {
    case .override(let data):
      return json(MockFixtureSet.Body(status: route == .pairingRedeem ? 201 : 200, data: data))
    case .selected(let selected) where selected.scenario == PushScenario.timeout.rawValue:
      return .hold(hold)
    case .selected(let selected):
      let body = selected.body
      if body.status == 204 { return noContent() }
      if route == .deviceRegister, (200...299).contains(body.status) {
        // `registered` echoes preferences and environment; `registered-unknown-environment` only preferences.
        let unknown = selected.scenario == PushScenario.registeredUnknownEnvironment.rawValue
        let echoed = echo(request: request.body, over: body.data, echoEnvironment: !unknown)
        return json(MockFixtureSet.Body(status: body.status, data: echoed))
      }
      let extra = !(200...299).contains(body.status) && selected.scenario == rateLimitedScenario
        ? [("Retry-After", rateLimitedRetryAfter)] : []
      return json(body, extra: extra)
    case nil:
      switch route {
      case .pairingRedeem:
        return json(push.redeemed)
      case .deviceRegister:
        let echoed = echo(request: request.body, over: push.registered.data, echoEnvironment: true)
        return json(MockFixtureSet.Body(status: push.registered.status, data: echoed))
      default:
        return noContent()
      }
    }
  }

  /// The registered body with the request's `preferences` (an object of three booleans) and, when
  /// `echoEnvironment`, its `environment` (`sandbox` or `production`) laid over it. `environment`, when given,
  /// replaces the fixture's environment first. Anything unusable leaves the fixture value. Re-serialised with sorted
  /// keys; the fixture bytes are returned unchanged if it is not a JSON object.
  static func echo(request: Data, over fixture: Data, echoEnvironment: Bool, environment: String? = nil) -> Data {
    guard var object = (try? JSONSerialization.jsonObject(with: fixture)) as? [String: Any] else { return fixture }
    if let environment { object["environment"] = environment }
    if let sent = (try? JSONSerialization.jsonObject(with: request)) as? [String: Any] {
      if let preferences = sent["preferences"] as? [String: Any], isPreferences(preferences) {
        object["preferences"] = preferences
      }
      if echoEnvironment, let value = sent["environment"] as? String, value == "sandbox" || value == "production" {
        object["environment"] = value
      }
    }
    return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes]))
      ?? fixture
  }

  /// Exactly the three severity members, each a JSON boolean.
  private static func isPreferences(_ object: [String: Any]) -> Bool {
    Set(object.keys) == ["critical", "warning", "info"] && object.values.allSatisfy(isBoolean)
  }

  private static func isBoolean(_ value: Any) -> Bool {
    guard let number = value as? NSNumber else { return false }
    return CFGetTypeID(number) == CFBooleanGetTypeID()
  }

  /// Exactly one `Authorization` field whose value is `Bearer ` followed by 43 base64url characters.
  static func isWellFormedBearer(_ values: [String]) -> Bool {
    guard values.count == 1, let value = values.first, value.hasPrefix("Bearer ") else { return false }
    return isCredential(value.dropFirst("Bearer ".count))
  }

  /// 43 base64url characters (`A–Z a–z 0–9 - _`).
  static func isCredential(_ text: Substring) -> Bool {
    text.utf8.count == 43 && text.utf8.allSatisfy { byte in
      (0x41...0x5A).contains(byte) || (0x61...0x7A).contains(byte) || (0x30...0x39).contains(byte)
        || byte == 0x2D || byte == 0x5F
    }
  }

  /// One `Content-Type` whose media type is `application/json` (parameters allowed).
  static func isJSONContentType(_ values: [String]) -> Bool {
    guard values.count == 1, let value = values.first else { return false }
    let media = value.split(separator: ";", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
    return media.trimmingCharacters(in: .whitespaces).lowercased() == "application/json"
  }

  private static func isJSONObject(_ body: Data) -> Bool {
    !body.isEmpty && (try? JSONSerialization.jsonObject(with: body)) is [String: Any]
  }

  private static func json(_ body: MockFixtureSet.Body, extra: [(String, String)] = []) -> MockReply {
    .response(HTTPResponse(
      status: body.status,
      headers: [("Content-Type", MockRouter.jsonContentType), ("Cache-Control", cacheControl)] + extra,
      body: body.data))
  }

  /// 204: no body and no `Content-Type`.
  private static func noContent() -> MockReply {
    .response(HTTPResponse(status: 204, headers: [("Cache-Control", cacheControl)], body: Data()))
  }
}
