import Foundation
import Testing
@testable import PulseKit

/// Row 6 under the two auth-failure profiles, and row 6b for the no-content `DELETE /api/push/device`.
@Suite("Classifier: auth-failure profile (row 6) and no-content responses (row 6b)")
struct ClassifierAuthProfileTests {
  typealias S = ClientTestSupport
  static let now = Date(timeIntervalSince1970: 1_800_000_000)

  static var register: Endpoint { .deviceRegister(body: Data("{}".utf8), credential: TestCredential.a) }
  static var redeem: Endpoint { .pairingRedeem(body: Data("{}".utf8)) }
  static var remove: Endpoint { .deviceRemove(credential: TestCredential.a) }

  static func classify(_ status: Int, _ headers: [String: String], body: String,
                       endpoint: Endpoint) -> ResponseDisposition {
    Classifier.classify(response: S.response(status, headers), body: S.data(body), endpoint: endpoint,
                        sentConditional: false, now: now)
  }

  static let unauthorized = #"{"code":"UNAUTHORIZED","message":"no"}"#

  // MARK: Row 6

  @Test("Under .nonPulse a 401/403 with an envelope stays unauthorized", arguments: [401, 403])
  func nonPulseProfile(_ status: Int) {
    #expect(Self.classify(status, S.json, body: Self.unauthorized, endpoint: .view(.alerts))
            == .failure(.nonPulse(.unauthorized(status: status))))
  }

  @Test("Under .envelope a 401 UNAUTHORIZED envelope is a server refusal")
  func envelope401() {
    #expect(Self.classify(401, S.json, body: Self.unauthorized, endpoint: Self.register)
            == .failure(.server(status: 401, code: .known(.unauthorized), message: "no", retryAfter: nil)))
  }

  @Test("Under .envelope a 403 PAIRING_REFUSED envelope is a server refusal")
  func envelope403PairingRefused() {
    #expect(Self.classify(403, S.json, body: #"{"code":"PAIRING_REFUSED","message":"m"}"#, endpoint: Self.redeem)
            == .failure(.server(status: 403, code: .known(.pairingRefused), message: "m", retryAfter: nil)))
  }

  @Test("Under .envelope an unknown code is carried as .unknown")
  func envelopeUnknownCode() {
    #expect(Self.classify(401, S.json, body: #"{"code":"FUTURE_CODE","message":"m"}"#, endpoint: Self.register)
            == .failure(.server(status: 401, code: .unknown("FUTURE_CODE"), message: "m", retryAfter: nil)))
  }

  @Test("Under .envelope an HTML page is still an auth proxy", arguments: [401, 403])
  func envelopeHTML(_ status: Int) {
    #expect(Self.classify(status, ["Content-Type": "text/html"], body: "<html>login</html>", endpoint: Self.register)
            == .failure(.nonPulse(.unauthorized(status: status))))
  }

  @Test("Under .envelope an empty body with no Content-Type is unauthorized", arguments: [401, 403])
  func envelopeEmpty(_ status: Int) {
    #expect(Self.classify(status, [:], body: "", endpoint: Self.redeem)
            == .failure(.nonPulse(.unauthorized(status: status))))
  }

  @Test("Under .envelope JSON that is not an envelope is unauthorized")
  func envelopeNotAnEnvelope() {
    #expect(Self.classify(401, S.json, body: #"{"error":"x"}"#, endpoint: Self.register)
            == .failure(.nonPulse(.unauthorized(status: 401))))
  }

  @Test("Under .envelope an envelope served as text/plain is unauthorized")
  func envelopeWrongMediaType() {
    #expect(Self.classify(401, ["Content-Type": "text/plain"], body: Self.unauthorized, endpoint: Self.register)
            == .failure(.nonPulse(.unauthorized(status: 401))))
  }

  @Test("Under .envelope a 403 NOT_READY is a server refusal, never .notReady")
  func envelopeNotReadyIsServer() {
    #expect(Self.classify(403, S.json, body: #"{"code":"NOT_READY","message":"m"}"#, endpoint: Self.register)
            == .failure(.server(status: 403, code: .known(.notReady), message: "m", retryAfter: nil)))
  }

  @Test("A 401 envelope under DELETE (.none) is a server refusal")
  func envelopeUnderDelete() {
    #expect(Self.classify(401, S.json, body: Self.unauthorized, endpoint: Self.remove)
            == .failure(.server(status: 401, code: .known(.unauthorized), message: "no", retryAfter: nil)))
  }

  // MARK: Row 6b

  struct NoContentRow: CustomStringConvertible, Sendable {
    let status: Int
    let headers: [String: String]
    let body: String
    let expected: ResponseDisposition
    var description: String { "\(status) \(headers["Content-Type"] ?? "no type")" }
  }

  static let noContentRows: [NoContentRow] = [
    .init(status: 204, headers: [:], body: "", expected: .success(body: Data(), etag: nil, contentType: nil)),
    .init(status: 204, headers: ["Content-Type": "application/json"], body: "",
          expected: .success(body: Data(), etag: nil, contentType: "application/json")),
    .init(status: 204, headers: ["Content-Type": "text/html"], body: "x",
          expected: .success(body: Data(), etag: nil, contentType: "text/html")),
    .init(status: 200, headers: ["Content-Type": "application/json"], body: "{}",
          expected: .failure(.nonPulse(.notJSON(contentType: "application/json")))),
    .init(status: 200, headers: [:], body: "", expected: .failure(.nonPulse(.notJSON(contentType: nil)))),
    .init(status: 202, headers: [:], body: "", expected: .failure(.nonPulse(.notJSON(contentType: nil)))),
    .init(status: 503, headers: ["Content-Type": "application/json"],
          body: #"{"code":"PUSH_UNAVAILABLE","message":"m"}"#,
          expected: .failure(.server(status: 503, code: .known(.pushUnavailable), message: "m", retryAfter: nil))),
    .init(status: 405, headers: ["Content-Type": "application/json"],
          body: #"{"code":"METHOD_NOT_ALLOWED","message":"m"}"#,
          expected: .failure(.server(status: 405, code: .known(.methodNotAllowed), message: "m", retryAfter: nil))),
    .init(status: 503, headers: ["Content-Type": "text/html"], body: "<html>down</html>",
          expected: .failure(.nonPulse(.notJSON(contentType: "text/html")))),
  ]

  @Test("The no-content table is non-empty")
  func noContentTableNonEmpty() { #expect(Self.noContentRows.count == 9) }

  @Test("Row 6b: only a 204 succeeds under DELETE, with the body discarded", arguments: noContentRows)
  func noContent(_ row: NoContentRow) {
    #expect(Self.classify(row.status, row.headers, body: row.body, endpoint: Self.remove) == row.expected)
  }

  // MARK: Retry-After

  @Test("A 429 RATE_LIMITED with Retry-After: 120 under redeem carries 120 s")
  func rateLimitedRetryAfter() {
    var headers = S.json
    headers["Retry-After"] = "120"
    #expect(Self.classify(429, headers, body: #"{"code":"RATE_LIMITED","message":"m"}"#, endpoint: Self.redeem)
            == .failure(.server(status: 429, code: .known(.rateLimited), message: "m", retryAfter: .seconds(120))))
  }

  @Test("A 401 refusal under .envelope reads Retry-After too")
  func envelopeRetryAfter() {
    var headers = S.json
    headers["Retry-After"] = "5"
    #expect(Self.classify(401, headers, body: Self.unauthorized, endpoint: Self.register)
            == .failure(.server(status: 401, code: .known(.unauthorized), message: "no", retryAfter: .seconds(5))))
  }
}
