import Foundation
@testable import PulseKit
import PulseMock

/// The assertion `FixtureDecoderRegistry` runs for every `push-*` group entry. It reads only the entry and its bytes;
/// fixtures are found through `contract/index.json`, never by a hard-coded path. Failures name fixtures and fields,
/// never fixture values (tokens, credentials and device ids stay out of test output).
enum PushFixtureCheck {
  static let groupPrefix = "push-"
  /// Index operation keys that are not HTTP operations, so they have no `ContractOperation` case.
  static let nonHTTPOperations: Set<String> = [
    "push-payload", "push-live-activity", FixtureDecoderRegistry.scopeParityOperation,
  ]

  static let pairingGroup = "push-pairing"
  static let deviceGroup = "push-device"
  static let payloadGroup = "push-payload"
  static let followGroup = "push-follow"
  static let unfollowGroup = "push-unfollow"
  static let liveActivityGroup = "push-live-activity"

  /// Dispatch on (group, kind). Any other pair throws `FixtureCheckFailure.unmodelledOperation`.
  static func verify(_ entry: FixtureEntry, _ data: Data) throws {
    guard let kind = entry.kind.known else { throw FixtureCheckFailure.unknownKind(entry.kind.rawValue) }
    switch (entry.group, kind) {
    case (pairingGroup, .request): try pairingRequest(entry, data)
    case (pairingGroup, .response): try pairingResponse(entry, data)
    case (deviceGroup, .request): try deviceRequest(entry, data)
    case (deviceGroup, .response): try deviceResponse(entry, data)
    case (followGroup, .request): try followRequest(entry, data)
    case (followGroup, .response): try followResponse(entry, data)
    case (pairingGroup, .error), (deviceGroup, .error), (followGroup, .error), (unfollowGroup, .error):
      try errorBody(entry, data)
    case (payloadGroup, .payload): try payload(entry, data)
    case (liveActivityGroup, .payload): try liveActivityPayload(entry, data)
    default:
      throw FixtureCheckFailure.unmodelledOperation(operation: entry.operation, kind: kind.rawValue)
    }
  }

  // MARK: Requests

  static func pairingRequest(_ entry: FixtureEntry, _ data: Data) throws {
    let object = try jsonObject(entry, data)
    let keysMatch = Set(object.keys) == ["token", "displayName"]
    let token = object["token"] as? String
    let name = object["displayName"] as? String
    var request: PairingRedeemRequest?
    if keysMatch, let token, let name {
      request = try? PairingRedeemRequest(validatingToken: token, displayName: name)
    }
    switch entry.expect {
    case .accept:
      guard keysMatch else { throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "key set {token, displayName}", actual: "other key set") }
      guard let request else { throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: "PairingRedeemRequest validation threw") }
      try roundTrip(entry, request, equals: object)
    case .reject:
      try requireRejection(entry)
      if request != nil { throw FixtureCheckFailure.acceptedButShouldReject(entry: entry.description) }
    }
  }

  static func deviceRequest(_ entry: FixtureEntry, _ data: Data) throws {
    let object = try jsonObject(entry, data)
    let keysMatch = Set(object.keys) == ["apnsToken", "environment", "preferences"]
    let environment = (object["environment"] as? String).flatMap(PushEnvironment.init(rawValue:))
    var preferences: NotificationPreferences?
    if let prefs = object["preferences"] as? [String: Any], Set(prefs.keys) == ["critical", "warning", "info"],
       let prefsData = try? JSONSerialization.data(withJSONObject: prefs) {
      preferences = try? JSONDecoder().decode(NotificationPreferences.self, from: prefsData)
    }
    var request: DeviceRegistrationRequest?
    if keysMatch, let hex = object["apnsToken"] as? String, let environment, let preferences {
      request = try? DeviceRegistrationRequest(validatingHex: hex, environment: environment, preferences: preferences)
    }
    switch entry.expect {
    case .accept:
      guard keysMatch else { throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "key set {apnsToken, environment, preferences}", actual: "other key set") }
      guard environment != nil else { throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: "environment is not a PushEnvironment") }
      guard preferences != nil else { throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: "preferences are not exactly three booleans") }
      guard let request else { throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: "DeviceRegistrationRequest validation threw") }
      try roundTrip(entry, request, equals: object)
    case .reject:
      try requireRejection(entry)
      if request != nil { throw FixtureCheckFailure.acceptedButShouldReject(entry: entry.description) }
    }
  }

  /// `{activityToken, startedAt}`: a 64…200-character hex token (either case: the server lowercases it) and an
  /// ISO-8601 start.
  static func followRequest(_ entry: FixtureEntry, _ data: Data) throws {
    let object = try jsonObject(entry, data)
    let keysMatch = Set(object.keys) == ["activityToken", "startedAt"]
    let token = object["activityToken"] as? String
    let tokenValid = token.map { t in
      (LiveActivityLimits.tokenMinChars...LiveActivityLimits.tokenMaxChars).contains(t.count) && t.allSatisfy(\.isHexDigit)
    } ?? false
    let startedValid = (object["startedAt"] as? String)?.date != nil
    let valid = keysMatch && tokenValid && startedValid
    switch entry.expect {
    case .accept:
      guard valid else {
        throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "a valid follow body", actual: "invalid body")
      }
      guard let body = try? JSONDecoder().decode(FollowBody.self, from: data) else {
        throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: "FollowBody did not decode")
      }
      try roundTrip(entry, body, equals: object)
    case .reject:
      try requireRejection(entry)
      if valid { throw FixtureCheckFailure.acceptedButShouldReject(entry: entry.description) }
    }
  }

  /// The client's encoding, parsed back with `JSONSerialization`, equals the fixture object.
  static func roundTrip(_ entry: FixtureEntry, _ request: some Encodable, equals object: [String: Any]) throws {
    guard let encoded = PushRequestEncoding.encode(request),
          let parsed = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any] else {
      throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: "request did not encode")
    }
    guard NSDictionary(dictionary: parsed).isEqual(to: object) else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "encoding equals the fixture", actual: "encoding differs")
    }
  }

  static func requireRejection(_ entry: FixtureEntry) throws {
    guard let rejection = entry.rejection else {
      throw FixtureCheckFailure.missingIndexField(field: "rejection", entry: entry.description)
    }
    guard rejection == APIErrorCode.invalidRequest.rawValue else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: APIErrorCode.invalidRequest.rawValue, actual: rejection)
    }
  }

  // MARK: Responses

  static func pairingResponse(_ entry: FixtureEntry, _ data: Data) throws {
    guard let response = try decodeAccepted(entry, { try JSONDecoder().decode(PairingRedeemResponse.self, from: data) })
    else { return }
    guard PairingRedemption(validating: response) != nil else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "credential and deviceId match their patterns", actual: "pattern mismatch")
    }
  }

  static func deviceResponse(_ entry: FixtureEntry, _ data: Data) throws {
    guard let response = try decodeAccepted(entry, { try JSONDecoder().decode(DeviceRegistrationResponse.self, from: data) })
    else { return }
    guard response.environment.known != nil else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "known environment", actual: "unknown environment")
    }
    guard PushLimits.isDeviceID(response.deviceId) else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "deviceId matches its pattern", actual: "pattern mismatch")
    }
    guard response.seenAt.date != nil else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "seenAt")
    }
  }

  /// Error fixtures carry an `ErrorEnvelope` with a contract (`.known`) code, and classify against their operation's
  /// endpoint as `.server(status, code, message, nil, reason)`, where `reason` is the envelope's string
  /// `details.reason` (`follow-limit`, `alert-not-found`) or nil. That includes the 401/403 fixtures, which exercise row 6
  /// under the `.envelope` profile.
  static func errorBody(_ entry: FixtureEntry, _ data: Data) throws {
    guard let envelope = try decodeAccepted(entry, { try JSONDecoder().decode(ErrorEnvelope.self, from: data) })
    else { return }
    guard envelope.code.known != nil else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "a contract error code", actual: "unknown code")
    }
    guard let status = entry.status else {
      throw FixtureCheckFailure.missingIndexField(field: "status", entry: entry.description)
    }
    guard let endpoint = endpoint(for: entry.operation) else {
      throw FixtureCheckFailure.unmodelledOperation(operation: entry.operation, kind: "error")
    }
    let response = HTTPURLResponse(url: URL(string: "https://pulse.example.com/")!, statusCode: status,
                                   httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
    let disposition = Classifier.classify(response: response, body: data, endpoint: endpoint,
                                          sentConditional: false, now: Date(timeIntervalSince1970: 1_800_000_000))
    let expected = ResponseDisposition.failure(.server(status: status, code: envelope.code,
                                                       message: envelope.message, retryAfter: nil,
                                                       reason: expectedReason(envelope)))
    guard disposition == expected else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "classified as .server(\(status), \(envelope.code.rawValue))", actual: "a different classification")
    }
  }

  /// The fixture's own `details.reason` when it is a string: what the classifier must carry on `.server`.
  static func expectedReason(_ envelope: ErrorEnvelope) -> String? {
    if case .string(let reason)? = envelope.details?["reason"] { reason } else { nil }
  }

  /// The endpoint an error fixture is classified against, by index operation key (credentials are
  /// `TestCredential.a`). `nil` for an operation that is not a push HTTP operation.
  static func endpoint(for operation: String) -> Endpoint? {
    switch ContractOperation(rawValue: operation) {
    case .pairingRedeem?: .pairingRedeem(body: Data("{}".utf8))
    case .deviceRegister?: .deviceRegister(body: Data("{}".utf8), credential: TestCredential.a)
    case .deviceRemove?: .deviceRemove(credential: TestCredential.a)
    case .follow?: followEndpoint(.put, expects: .json, body: Data("{}".utf8))
    case .unfollow?: followEndpoint(.delete, expects: .none, body: nil)
    default: nil
    }
  }

  /// A follow-route endpoint built directly: PulseKit has no follow builders yet, and this check needs only the
  /// classification inputs (bearer auth, the `.envelope` auth profile, the expected media type).
  static func followEndpoint(_ method: HTTPMethod, expects: ExpectedMediaType, body: Data?) -> Endpoint {
    Endpoint(operation: method == .put ? .follow : .unfollow, method: method,
             path: [.literal("api"), .literal("push"), .literal("device"), .literal("follows"),
                    .parameter("0000000000000001")],
             query: [], conditionalView: nil, timeout: .seconds(10), expects: expects, headers: [:], body: body,
             authorization: BearerAuthorization(TestCredential.a), authFailure: .envelope)
  }

  static func followResponse(_ entry: FixtureEntry, _ data: Data) throws {
    guard let result = try decodeAccepted(entry, { try JSONDecoder().decode(FollowResult.self, from: data) })
    else { return }
    guard result.endsAt.date != nil else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "endsAt")
    }
    guard result.fingerprint.wholeMatch(of: /[0-9a-f]{16}/) != nil else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "fingerprint")
    }
  }

  // MARK: Payload

  static func payload(_ entry: FixtureEntry, _ data: Data) throws {
    guard let payload = try decodeAccepted(entry, { try JSONDecoder().decode(PushPayload.self, from: data) })
    else { return }
    guard payload.pulse != nil else { throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "pulse") }
    guard data.count <= PushLimits.payloadBytes else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "≤ \(PushLimits.payloadBytes) bytes", actual: "\(data.count) bytes")
    }
    guard payload.aps.alert.title.utf8.count <= PushLimits.titleBytes else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "title ≤ \(PushLimits.titleBytes) bytes", actual: "\(payload.aps.alert.title.utf8.count) bytes")
    }
    guard payload.aps.alert.body.utf8.count <= PushLimits.bodyBytes else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "body ≤ \(PushLimits.bodyBytes) bytes", actual: "\(payload.aps.alert.body.utf8.count) bytes")
    }
    switch entry.scenario {
    case "no-badge" where payload.aps.badge != nil:
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "aps.badge")
    case "test" where payload.pulse?.collapseId != nil:
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "pulse.collapseId")
    default: break
    }
    try UnknownEnumProbe.verify(entry, decoded: payload)
  }

  // MARK: Live Activity payload

  /// `aps.event`, which ActivityKit consumes. No PulseKit type models it, so the probe uses this test-side type.
  enum AlertActivityEvent: String, CaseIterable, Sendable, Hashable { case update, end }

  /// The Live Activity APNs body. `content-state` decodes with `JSONDecoder()` exactly as ActivityKit decodes it.
  struct LiveActivityPayload: Decodable {
    struct APS: Decodable {
      let contentState: AlertActivityState
      let event: OpenEnum<AlertActivityEvent>
      let timestamp: Int
      let staleDate: Int?
      let dismissalDate: Int?
      enum CodingKeys: String, CodingKey {
        case event, timestamp
        case contentState = "content-state", staleDate = "stale-date", dismissalDate = "dismissal-date"
      }
    }
    let aps: APS
  }

  static func liveActivityPayload(_ entry: FixtureEntry, _ data: Data) throws {
    guard let payload = try decodeAccepted(entry, { try JSONDecoder().decode(LiveActivityPayload.self, from: data) })
    else { return }
    guard data.count <= LiveActivityLimits.payloadBytes else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "≤ \(LiveActivityLimits.payloadBytes) bytes", actual: "\(data.count) bytes")
    }
    let state = payload.aps.contentState
    guard state.startsAt.date != nil else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "content-state.startsAt")
    }
    // `update-<status>` and `end-resolved` name the event and, where given, the status.
    if entry.scenario.hasPrefix("update-") || entry.scenario.hasPrefix("end-") {
      let event = entry.scenario.hasPrefix("update-") ? AlertActivityEvent.update : .end
      guard payload.aps.event == .known(event) else {
        throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "aps.event")
      }
      if event == .end, payload.aps.dismissalDate == nil {
        throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "aps.dismissal-date")
      }
      let suffix = String(entry.scenario.drop { $0 != "-" }.dropFirst())
      if let status = AlertActivityStatus(rawValue: suffix), state.status != .known(status) {
        throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "content-state.status")
      }
    }
    try UnknownEnumProbe.verify(entry, decoded: payload)
  }

  // MARK: Helpers

  static func jsonObject(_ entry: FixtureEntry, _ data: Data) throws -> [String: Any] {
    guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
      throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: "not a JSON object")
    }
    return object
  }

  /// Applies `expect` to a decode: the value for `accept`; `nil` for a correct `reject`.
  static func decodeAccepted<T>(_ entry: FixtureEntry, _ body: () throws -> T) throws -> T? {
    try FixtureDecoderRegistry.expectDecodes(entry, { try body() }) as? T
  }
}
