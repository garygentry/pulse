import Foundation
import Testing
@testable import PulseKit
import PulseMock

@Suite("Session response handling", .tags(.fixtures))
struct SessionShapeTests {
  typealias S = ClientTestSupport

  /// The session path of the request pipeline after transport: classify, shape check, decode.
  static func handle(status: Int, contentType: String?, body: Data) -> Result<SessionPayload, PulseError> {
    var headers: [String: String] = ["Location": "https://login.example.com/"]
    if let contentType { headers["Content-Type"] = contentType }
    let endpoint = Endpoint.session(announcing: .current)
    switch Classifier.classify(response: S.response(status, headers), body: body, endpoint: endpoint,
                               sentConditional: false, now: Date()) {
    case .failure(let error):
      return .failure(error)
    case .notModified:
      return .failure(.nonPulse(.redirect(status: status)))
    case .success(let body, _, let contentType):
      guard Classifier.hasPulseSessionShape(body) else { return .failure(.nonPulse(.notJSON(contentType: contentType))) }
      do throws(PulseError) {
        return .success(try Classifier.decode(SessionPayload.self, from: body, operation: .session,
                                              decoder: JSONDecoder()))
      } catch {
        return .failure(error)
      }
    }
  }

  static let json = "application/json"

  @Test("A Pulse session with a contract decodes and is compatible")
  func compatibleSession() throws {
    let body = #"{"authMode":"none","capabilities":{"ack":false,"proposeEstateEdit":false,"silence":false},"contract":{"major":1,"minor":1,"capabilities":["push"]},"identity":null}"#
    let payload = try Self.handle(status: 200, contentType: Self.json, body: S.data(body)).get()
    #expect(payload.contract?.capabilities == ["push"])
    #expect(Compatibility.decide(client: .current, session: payload) == .compatible)
  }

  static var sessionFixtures: [String] {
    (try? ContractFixtures.entries())?
      .filter { $0.group == "session" && $0.kind == .known(.response) }
      .map(\.path) ?? []
  }

  @Test("Every committed session response fixture is Pulse-shaped and decodes")
  func sessionFixturesDecode() throws {
    let paths = Self.sessionFixtures
    #expect(!paths.isEmpty)
    for path in paths {
      let result = Self.handle(status: 200, contentType: Self.json, body: try ContractFixtures.data(path))
      #expect((try? result.get()) != nil, "\(path): \(result)")
    }
  }

  @Test("A Pulse-shaped session with no contract decodes and decides serverTooOld")
  func noContract() throws {
    let wrapper = try S.object("fixtures/handshake/server-too-old-absent.json")
    let session = try S.serialise(try #require(wrapper["session"]))
    let payload = try Self.handle(status: 200, contentType: Self.json, body: session).get()
    #expect(payload.contract == nil)
    #expect(Compatibility.decide(client: .current, session: payload) == .serverTooOld)
  }

  @Test("JSON from another service is not Pulse, never server too old", arguments: ["{}", #"{"status":"ok"}"#])
  func otherJSON(_ body: String) {
    #expect(Self.handle(status: 200, contentType: Self.json, body: S.data(body))
            == .failure(.nonPulse(.notJSON(contentType: Self.json))))
  }

  @Test("An HTML login page is not JSON")
  func htmlLoginPage() {
    #expect(Self.handle(status: 200, contentType: "text/html; charset=utf-8", body: S.data("<html>"))
            == .failure(.nonPulse(.notJSON(contentType: "text/html; charset=utf-8"))))
  }

  @Test("A redirect to a login page is a refused redirect")
  func redirectToLogin() {
    #expect(Self.handle(status: 302, contentType: nil, body: Data())
            == .failure(.nonPulse(.redirect(status: 302))))
  }

  @Test("A Pulse-shaped session with a malformed field is a decoding error")
  func malformedField() throws {
    let body = #"{"authMode":"none","capabilities":"all","contract":null,"identity":null}"#
    guard case .failure(.decoding(let d)) = Self.handle(status: 200, contentType: Self.json, body: S.data(body)) else {
      Issue.record("expected a decoding failure")
      return
    }
    #expect(d.operation == .session)
    #expect(d.codingPath == "capabilities")
    #expect(d.kind.hasPrefix("typeMismatch"))
  }

  @Test("An unknown authMode is tolerated, not a failure")
  func unknownAuthMode() throws {
    let body = #"{"authMode":"future","capabilities":{"ack":false,"proposeEstateEdit":false,"silence":false},"contract":{"major":1,"minor":0,"capabilities":[]},"identity":null}"#
    let payload = try Self.handle(status: 200, contentType: Self.json, body: S.data(body)).get()
    #expect(payload.authMode == .unknown("future"))
  }
}
