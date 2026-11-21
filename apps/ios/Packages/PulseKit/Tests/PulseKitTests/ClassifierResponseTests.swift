import Foundation
import Testing
@testable import PulseKit

@Suite("Classifier: HTTP responses (rows 5a–11)")
struct ClassifierResponseTests {
  typealias S = ClientTestSupport
  static let now = Date(timeIntervalSince1970: 1_800_000_000)

  static func classify(_ status: Int, _ headers: [String: String] = S.json, body: String = "{}",
                       endpoint: Endpoint = .view(.overview), sentConditional: Bool = false) -> ResponseDisposition {
    Classifier.classify(response: S.response(status, headers), body: S.data(body), endpoint: endpoint,
                        sentConditional: sentConditional, now: now)
  }

  static func classify(_ status: Int, fixture: String, endpoint: Endpoint = .view(.overview)) throws
    -> ResponseDisposition {
    Classifier.classify(response: S.response(status, S.json), body: try ContractFixtures.data(fixture),
                        endpoint: endpoint, sentConditional: false, now: now)
  }

  // Row 5a
  @Test("Row 5a: a 304 answering our If-None-Match is not modified")
  func row5aNotModified() {
    #expect(Self.classify(304, [:], body: "", sentConditional: true) == .notModified)
  }

  // Row 5
  @Test("Row 5: a 3xx, and a 304 that answers no If-None-Match, is a refused redirect",
        arguments: [301, 302, 304, 307, 308])
  func row5Redirect(_ status: Int) {
    #expect(Self.classify(status, ["Location": "https://login.example.com/"], body: "")
            == .failure(.nonPulse(.redirect(status: status))))
  }

  // Row 6
  @Test("Row 6: 401 and 403 are unauthorized, even with a Pulse error body", arguments: [401, 403])
  func row6Unauthorized(_ status: Int) {
    #expect(Self.classify(status, body: #"{"code":"UNAUTHORIZED","message":"no"}"#)
            == .failure(.nonPulse(.unauthorized(status: status))))
  }

  // Row 7
  @Test("Row 7: an unexpected media type is not JSON, carrying the raw header")
  func row7MediaType() {
    #expect(Self.classify(200, ["Content-Type": "text/html; charset=utf-8"], body: "<html>")
            == .failure(.nonPulse(.notJSON(contentType: "text/html; charset=utf-8"))))
    #expect(Self.classify(200, [:], body: "{}") == .failure(.nonPulse(.notJSON(contentType: nil))))
    #expect(Self.classify(502, ["Content-Type": "text/html"], body: "<html>Bad gateway</html>")
            == .failure(.nonPulse(.notJSON(contentType: "text/html"))))
    #expect(Self.classify(200, S.json, body: "{}", endpoint: .events(lastEventID: nil))
            == .failure(.nonPulse(.notJSON(contentType: S.json["Content-Type"]))))
  }

  // Success row
  @Test("Success: a 2xx with the expected media type is decoded, with a non-empty ETag kept")
  func successRow() {
    #expect(Self.classify(200, ["Content-Type": "application/json; charset=utf-8", "ETag": "\"a\""])
            == .success(body: S.data("{}"), etag: "\"a\"", contentType: "application/json; charset=utf-8"))
    #expect(Self.classify(200, ["Content-Type": "Application/JSON", "ETag": ""])
            == .success(body: S.data("{}"), etag: nil, contentType: "Application/JSON"))
    #expect(Self.classify(200, ["Content-Type": "text/event-stream"], body: "", endpoint: .events(lastEventID: nil))
            == .success(body: Data(), etag: nil, contentType: "text/event-stream"))
  }

  // Row 8
  @Test("Row 8: 503 NOT_READY is notReady")
  func row8NotReady() throws {
    #expect(try Self.classify(503, fixture: "fixtures/alerts/error-not-ready.json", endpoint: .view(.alerts))
            == .failure(.notReady))
    #expect(try Self.classify(500, fixture: "fixtures/alerts/error-not-ready.json")
            == .failure(.server(status: 500, code: .known(.notReady), message: "Current data is not ready yet.",
                                retryAfter: nil)))
  }

  // Row 9
  static let bundleFixtures = ["incoherent", "missing", "structure", "unparseable", "unreadable", "version"]

  @Test("Row 9: each 503 bundle error body is a bundle error with its kind and message", arguments: bundleFixtures)
  func row9Bundle(_ name: String) throws {
    let path = "fixtures/errors/bundle-error-\(name).json"
    let body = try ContractFixtures.decode(BundleErrorBody.self, path)
    #expect(try Self.classify(503, fixture: path)
            == .failure(.bundle(kind: body.kind, message: body.message)))
    #expect(body.kind == .known(BundleErrorKind(rawValue: name)!))
  }

  @Test("Row 9: an ESTATE_BUNDLE_ body that is not a full bundle body falls through to a server error")
  func row9FallsThrough() {
    #expect(Self.classify(503, body: #"{"code":"ESTATE_BUNDLE_MISSING","message":"gone"}"#)
            == .failure(.server(status: 503, code: .known(.estateBundleMissing), message: "gone", retryAfter: nil)))
  }

  // Row 10
  @Test("Row 10: any other error envelope is a server error with its code, message and Retry-After")
  func row10Server() throws {
    #expect(try Self.classify(500, fixture: "fixtures/errors/unknown-enum-api-error-code.json")
            == .failure(.server(status: 500, code: .unknown("future-value"), message: "The request is invalid.",
                                retryAfter: nil)))
    #expect(Self.classify(503, S.json.merging(["Retry-After": "120"]) { $1 },
                          body: #"{"code":"HISTORY_OVERLOADED","message":"busy"}"#)
            == .failure(.server(status: 503, code: .known(.historyOverloaded), message: "busy",
                                retryAfter: .seconds(120))))
    #expect(Self.classify(400, body: #"{"code":"INVALID_REQUEST","message":"bad"}"#,
                          endpoint: .events(lastEventID: nil))
            == .failure(.server(status: 400, code: .known(.invalidRequest), message: "bad", retryAfter: nil)))
  }

  // Row 10a
  @Test("Row 10a: a JSON error body that is neither envelope nor bundle is not a Pulse response")
  func row10aOtherJSON() {
    let ct = S.json["Content-Type"]
    #expect(Self.classify(500, body: #"{"error":"x"}"#) == .failure(.nonPulse(.notJSON(contentType: ct))))
    #expect(Self.classify(500, body: #"{"code":"X"}"#) == .failure(.nonPulse(.notJSON(contentType: ct))))
    #expect(Self.classify(500, body: "not json") == .failure(.nonPulse(.notJSON(contentType: ct))))
  }

  // Row S
  @Test("Row S: a session body without a non-null authMode is not a Pulse session")
  func rowSSessionShape() throws {
    #expect(!Classifier.hasPulseSessionShape(S.data("{}")))
    #expect(!Classifier.hasPulseSessionShape(S.data(#"{"status":"ok"}"#)))
    #expect(!Classifier.hasPulseSessionShape(S.data(#"{"authMode":null}"#)))
    #expect(!Classifier.hasPulseSessionShape(S.data("[1]")))
    #expect(!Classifier.hasPulseSessionShape(S.data("nope")))
    #expect(Classifier.hasPulseSessionShape(try ContractFixtures.data("fixtures/session/typical.json")))
  }

  // Row 11
  @Test("Row 11: a 2xx body that fails to decode is a decoding error naming the operation")
  func row11Decoding() {
    #expect(throws: PulseError.decoding(DecodingDiagnostics(operation: .alerts, codingPath: "", kind: "dataCorrupted"))) {
      _ = try Classifier.decode(AlertsPayload.self, from: S.data("not json"), operation: .alerts,
                                decoder: JSONDecoder())
    }
    #expect(throws: PulseError.decoding(DecodingDiagnostics(operation: .overview, codingPath: "alertCounts",
                                                            kind: "keyNotFound"))) {
      _ = try Classifier.decode(OverviewSnapshotV2.self, from: S.data("{}"), operation: .overview,
                                decoder: JSONDecoder())
    }
  }

  @Test("Media types are compared without parameters, case-insensitively")
  func mediaTypeParsing() {
    #expect(Classifier.mediaType(of: "application/json; charset=utf-8") == "application/json")
    #expect(Classifier.mediaType(of: " Text/Event-Stream ") == "text/event-stream")
    #expect(Classifier.mediaType(of: nil) == nil)
  }
}
