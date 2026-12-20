import Foundation
import PulseKit

/// What the mock's write path does.
public enum MockWriteMode: Sendable, Hashable, CustomStringConvertible {
  /// No `writes` capability: every mutation route answers 404 `API_NOT_FOUND` (a server older than contract 1.2).
  /// The default.
  case unsupported
  /// Writes are advertised and succeed.
  case available
  /// Writes are advertised and fail as `denial` describes.
  case denied(MockWriteDenial)

  /// CLI form: `unsupported`, `available`, `denied:<reason>`, `denied:proxy`, `denied:header-dropped`.
  public var description: String {
    switch self {
    case .unsupported: "unsupported"
    case .available: "available"
    case .denied(.refused(let reason)): "denied:\(reason.rawValue)"
    case .denied(.proxy): "denied:proxy"
    case .denied(.headerDropped): "denied:header-dropped"
    }
  }

  /// Parses the CLI form (`description`'s grammar). `nil` for an unknown mode or reason.
  public init?(argument: String) {
    switch argument {
    case "unsupported": self = .unsupported
    case "available": self = .available
    case "denied:proxy": self = .denied(.proxy)
    case "denied:header-dropped": self = .denied(.headerDropped)
    case _ where argument.hasPrefix("denied:"):
      guard let reason = MutationRefusalReason(rawValue: String(argument.dropFirst("denied:".count))) else {
        return nil
      }
      self = .denied(.refused(reason))
    default: return nil
    }
  }
}

/// One way writes fail in the mock.
public enum MockWriteDenial: Sendable, Hashable {
  /// A Pulse refusal with this reason, answered with the server's status and code for it.
  case refused(MutationRefusalReason)
  /// The proxy refuses the phone: 401 with an HTML body and no envelope, on writes only.
  case proxy
  /// The proxy drops `X-Pulse-Device`: writes answer 403 `cross-origin`.
  case headerDropped
}

/// One applied write as the mock saw it: a non-replayed success. Holds no credential, key or body text.
public struct MockWriteRecord: Sendable, Hashable {
  /// The operation.
  public let operation: MockOperation
  /// The alert fingerprint (acknowledge, remove acknowledgement, create silence) or the silence id (expire).
  public let target: String
  /// FNV-1a 64 of the `Idempotency-Key`, 16 lowercase hex characters, so tests compare keys without storing them.
  public let keyHash: String
  /// Monotonic receive time.
  public let receivedAt: ContinuousClock.Instant

  /// FNV-1a 64 of `key`'s UTF-8 bytes, as 16 lowercase hex characters.
  public static func keyHash(_ key: String) -> String { hex16(fnv1a64(Data(key.utf8))) }
}

/// The idempotency store key: one route and one `Idempotency-Key`.
struct ReplayKey: Sendable, Hashable {
  let operation: MockOperation
  let key: String
}

/// A stored mutation response, replayed for a repeated key with the same body.
struct StoredReply: Sendable, Hashable {
  /// FNV-1a 64 of the request body that produced it.
  let bodyHash: UInt64
  let status: Int
  let body: Data
  /// The `x-request-id` it was first sent with.
  let requestID: String
}

/// The write and follow switches, read and updated under the server lock.
struct WriteSwitches: Sendable, Hashable {
  var mode: MockWriteMode = .unsupported
  /// Added before any mutation response is sent (`MockReply.delayed`). Default zero.
  var latency: Duration = .zero
  /// Idempotency store: (route, key) → stored response. Never expires during a run.
  var replay: [ReplayKey: StoredReply] = [:]
  /// Followed fingerprints, oldest first.
  var follows: [String] = []
  /// Monotonic counter for synthesized `requestId` and `silenceId`.
  var sequence = 0
  /// Applied (non-replayed, 2xx) writes, oldest first.
  var applied: [MockWriteRecord] = []
  /// The session omits its `device` block even when `X-Pulse-Device` was sent (`setDeviceBlockOmitted`).
  var deviceBlockOmitted = false
  /// Set by the `/__mock/writes` control route for `denied`: the denial the session's `device` block reports.
  /// Cleared by `setWrites` and by an `available` control request.
  var sessionDenial: DeviceWriteDenialCode? = nil
}

/// Answers the four mutation routes. Pure, like `MockRouter.reply`: no I/O and no locks; it only advances
/// `writes.sequence` and stores replayable responses in `writes.replay`.
///
/// Order of checks, the first that applies answers:
/// 1. mode `.unsupported` → 404 `API_NOT_FOUND`.
/// 2. mode `.denied(.proxy)` → 401 HTML (`MockRouter.nonPulseBody`).
/// 3. no `X-Pulse-Device`, or `.denied(.headerDropped)` → `cross-origin`.
/// 4. `X-Pulse-Device` repeated or malformed, the device revoked, or push off → `device-unauthorized`.
/// 5. `.denied(.refused(r))` → `r`.
/// 6. content type not JSON, body not a JSON object, a required member missing or mistyped → `invalid-body`.
/// 7. body over `MutationLimits.bodyBytes` → `body-too-large`.
/// 8. `Idempotency-Key` missing, repeated or invalid → `missing-idempotency-key`.
/// 9. a seen (route, key): same body → the stored response with `Idempotency-Replayed: true`; else
///    `idempotency-conflict`.
/// 10. override → 200 with it; `timeout` selection → hold; other selection → its fixture.
/// 11. a synthesized success.
///
/// Rows 10–11 store the response for replay (a refusal never is) and, when it is a 2xx, append a `MockWriteRecord` to
/// `writes.applied`; a replay (row 9) records nothing. Every response carries
/// `Cache-Control: private, no-store` and `x-request-id`, and is `.delayed` when `writes.latency` is positive.
enum MutationRouter {
  static let cacheControl = "private, no-store"
  static let replayedHeader = "Idempotency-Replayed"

  /// A refusal's HTTP status and envelope code.
  struct Refusal: Sendable, Hashable {
    let status: Int
    let code: String
  }

  /// Status and code per refusal reason, as the server answers them.
  static let refusals: [MutationRefusalReason: Refusal] = Dictionary(
    uniqueKeysWithValues: MutationRefusalReason.allCases.map { ($0, refusal(for: $0)) })

  /// No `default`: a new reason fails to compile until it has a row.
  private static func refusal(for reason: MutationRefusalReason) -> Refusal {
    switch reason {
    case .untrustedIdentity, .crossOrigin, .capabilityFalse, .clientNotPermitted:
      Refusal(status: 403, code: "INVALID_REQUEST")
    case .deviceUnauthorized:
      Refusal(status: 401, code: "UNAUTHORIZED")
    case .writePathDegraded, .auditUnavailable:
      Refusal(status: 503, code: "SOURCE_UNAVAILABLE")
    case .invalidBody, .missingIdempotencyKey:
      Refusal(status: 400, code: "INVALID_REQUEST")
    case .bodyTooLarge:
      Refusal(status: 413, code: "INVALID_REQUEST")
    case .idempotencyConflict, .staleProposal:
      Refusal(status: 409, code: "INVALID_REQUEST")
    case .alertNotFiring, .silenceGone, .entityNotFound:
      Refusal(status: 404, code: "TARGET_NOT_FOUND")
    case .writeFailed, .internal:
      Refusal(status: 500, code: "INTERNAL_ERROR")
    case .upstreamTimeout:
      Refusal(status: 504, code: "SOURCE_TIMEOUT")
    case .upstreamTransport, .upstreamUpstreamStatus, .upstreamMalformedJSON, .upstreamInvalidShape,
         .upstreamIncompatible, .upstreamOverflow, .upstreamDisabled:
      Refusal(status: 502, code: "SOURCE_UNAVAILABLE")
    }
  }

  /// The envelope message per code (the contract fixtures' text).
  static func message(for code: String) -> String {
    switch code {
    case "UNAUTHORIZED": "Missing or invalid credential."
    case "SOURCE_UNAVAILABLE": "The required upstream source is unavailable."
    case "TARGET_NOT_FOUND": "The requested target does not exist."
    case "INTERNAL_ERROR": "An unexpected server error occurred."
    case "SOURCE_TIMEOUT": "The request exceeded its deadline."
    default: "The request is invalid."
    }
  }

  static func reply(
    to request: HTTPRequest,
    route: MockRoute,
    writes: inout WriteSwitches,
    push: PushSwitches,
    fixtures: MockFixtureSet,
    selection: MockSelection,
    hold: Duration,
    now: Date = .now,
    receivedAt: ContinuousClock.Instant = .now
  ) -> MockReply {
    writes.sequence += 1
    let sequence = writes.sequence
    let requestID = "req_mock_\(sequence)"
    let latency = writes.latency

    func send(
      _ status: Int, _ body: Data, contentType: String = MockRouter.jsonContentType, requestID: String = requestID,
      extra: [(String, String)] = []
    ) -> MockReply {
      let response = HTTPResponse(
        status: status,
        headers: [("Content-Type", contentType), ("Cache-Control", cacheControl), ("x-request-id", requestID)]
          + extra,
        body: body)
      return latency > .zero ? .delayed(response, latency) : .response(response)
    }
    func refuse(_ reason: MutationRefusalReason) -> MockReply {
      let refusal = refusals[reason] ?? refusal(for: reason)
      return send(refusal.status, envelope(refusal, reason: reason, requestID: requestID))
    }

    // 1–5: capability, proxy, device header, forced refusal.
    let mode = writes.mode
    if mode == .unsupported { return send(fixtures.apiNotFound.status, fixtures.apiNotFound.data) }
    if mode == .denied(.proxy) {
      return send(401, MockRouter.nonPulseBody, contentType: "text/html; charset=utf-8")
    }
    let device = request.headers.values("x-pulse-device")
    if device.isEmpty || mode == .denied(.headerDropped) { return refuse(.crossOrigin) }
    guard device.count == 1, let credential = device.first, PushRouter.isCredential(Substring(credential)),
          !push.revoked, push.capability
    else { return refuse(.deviceUnauthorized) }
    if case .denied(.refused(let reason)) = mode { return refuse(reason) }

    // 6–8: body and key.
    guard PushRouter.isJSONContentType(request.headers.values("content-type")),
          let object = (try? JSONSerialization.jsonObject(with: request.body)) as? [String: Any],
          hasRequiredMembers(object, for: route)
    else { return refuse(.invalidBody) }
    if request.body.count > MutationLimits.bodyBytes { return refuse(.bodyTooLarge) }
    let keys = request.headers.values("idempotency-key")
    guard keys.count == 1, let key = keys.first, MutationLimits.isIdempotencyKey(key) else {
      return refuse(.missingIdempotencyKey)
    }

    // 9: replay.
    guard let operation = MockOperation.keys(for: route).first else { return refuse(.internal) }
    let replayKey = ReplayKey(operation: operation, key: key)
    let bodyHash = fnv1a64(request.body)
    if let stored = writes.replay[replayKey] {
      guard stored.bodyHash == bodyHash else { return refuse(.idempotencyConflict) }
      return send(stored.status, stored.body, requestID: stored.requestID, extra: [(replayedHeader, "true")])
    }

    // 10–11: selection, then the synthesized success. Both are stored for replay.
    func store(_ status: Int, _ body: Data) -> MockReply {
      writes.replay[replayKey] = StoredReply(bodyHash: bodyHash, status: status, body: body, requestID: requestID)
      if (200...299).contains(status) {
        let target = (route == .mutationSilenceExpire ? object["silenceId"] : object["fingerprint"]) as? String ?? ""
        writes.applied.append(MockWriteRecord(
          operation: operation, target: target, keyHash: MockWriteRecord.keyHash(key), receivedAt: receivedAt))
      }
      return send(status, body)
    }
    switch selection.resolve(route) {
    case .override(let data):
      return store(200, data)
    case .selected(let selected) where selected.scenario == PushScenario.timeout.rawValue:
      return .hold(hold)
    case .selected(let selected):
      // A refusal is never stored, as on the server.
      if selected.scenario.hasPrefix("refused-") { return send(selected.body.status, selected.body.data) }
      return store(selected.body.status, selected.body.data)
    case nil:
      let result = synthesizedResult(for: route, request: object, sequence: sequence, now: now)
      return store(200, serialise(["outcome": "succeeded", "requestId": requestID, "result": result]))
    }
  }

  /// `{code, details: {reason, requestId}, message}`, sorted keys.
  static func envelope(_ refusal: Refusal, reason: MutationRefusalReason, requestID: String) -> Data {
    serialise([
      "code": refusal.code,
      "details": ["reason": reason.rawValue, "requestId": requestID],
      "message": message(for: refusal.code),
    ])
  }

  /// The members each body must carry with the right JSON type; optional members, when present, are a string or
  /// null.
  static func hasRequiredMembers(_ object: [String: Any], for route: MockRoute) -> Bool {
    func string(_ name: String) -> Bool { object[name] is String }
    func optionalString(_ name: String) -> Bool { object[name] == nil || object[name] is String || object[name] is NSNull }
    switch route {
    case .mutationAck: return string("fingerprint") && optionalString("note")
    case .mutationAckRemove: return string("fingerprint")
    case .mutationSilence:
      return string("fingerprint") && object["matchers"] is [Any] && string("endsAt") && string("rationale")
    case .mutationSilenceExpire: return string("silenceId") && optionalString("rationale")
    default: return false
    }
  }

  /// The default success `result` for a route, built from the (already validated) request body.
  static func synthesizedResult(
    for route: MockRoute, request: [String: Any], sequence: Int, now: Date
  ) -> [String: Any] {
    let fingerprint = request["fingerprint"] as? String ?? ""
    switch route {
    case .mutationAck:
      return ["fingerprint": fingerprint, "at": Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(now)]
    case .mutationAckRemove:
      return ["fingerprint": fingerprint, "removed": true]
    case .mutationSilence:
      return ["silenceId": "mock-silence-\(sequence)", "endsAt": request["endsAt"] as? String ?? ""]
    default:
      return ["silenceId": request["silenceId"] as? String ?? ""]
    }
  }

  private static func serialise(_ object: [String: Any]) -> Data {
    (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
  }
}
