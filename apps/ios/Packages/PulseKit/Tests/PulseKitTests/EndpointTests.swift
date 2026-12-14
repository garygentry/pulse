import Foundation
import Testing
@testable import PulseKit

@Suite("Endpoint descriptions and URL building")
struct EndpointTests {
  struct Shape: CustomStringConvertible, Sendable {
    let name: String
    let endpoint: Endpoint
    let operation: ContractOperation
    let method: HTTPMethod
    let path: String
    let conditional: ViewKind?
    let timeout: Duration
    let expects: ExpectedMediaType
    var description: String { name }
  }

  static let shapes: [Shape] = [
    Shape(name: "session", endpoint: .session(announcing: .current), operation: .session, method: .get, path: "/api/session",
          conditional: nil, timeout: .seconds(8), expects: .json),
    Shape(name: "overview", endpoint: .view(.overview), operation: .overview, method: .get, path: "/api/overview",
          conditional: .overview, timeout: .seconds(15), expects: .json),
    Shape(name: "alerts", endpoint: .view(.alerts), operation: .alerts, method: .get, path: "/api/alerts",
          conditional: .alerts, timeout: .seconds(15), expects: .json),
    Shape(name: "estate", endpoint: .view(.estate), operation: .estate, method: .get, path: "/api/estate",
          conditional: .estate, timeout: .seconds(15), expects: .json),
    Shape(name: "timeline", endpoint: .view(.timeline), operation: .timeline, method: .get, path: "/api/timeline",
          conditional: .timeline, timeout: .seconds(15), expects: .json),
    Shape(name: "estate history", endpoint: .estateHistory(.known(.estateLiveness), range: nil),
          operation: .estateHistory, method: .get, path: "/api/history/estate/estate.liveness", conditional: nil,
          timeout: .seconds(15), expects: .json),
    Shape(name: "target history",
          endpoint: .targetHistory(drilldownID: "host-1", query: .known(.hostCPUUtilization), range: nil),
          operation: .targetHistory, method: .get, path: "/api/history/target/host-1/host.cpu.utilization", conditional: nil,
          timeout: .seconds(15), expects: .json),
    Shape(name: "alert history", endpoint: .alertHistory(range: nil), operation: .alertHistory, method: .get,
          path: "/api/history/alerts", conditional: nil, timeout: .seconds(15), expects: .json),
    Shape(name: "check history", endpoint: .checkHistory(endpoint: "edge", range: nil), operation: .checkHistory, method: .get,
          path: "/api/history/checks/edge", conditional: nil, timeout: .seconds(15), expects: .json),
    Shape(name: "events", endpoint: .events(lastEventID: nil), operation: .events, method: .get, path: "/api/events",
          conditional: nil, timeout: .seconds(60), expects: .eventStream),
  ] + pushShapes

  static let pushShapes: [Shape] = [
    Shape(name: "pairing redeem", endpoint: .pairingRedeem(body: Data("{}".utf8)), operation: .pairingRedeem,
          method: .post, path: "/api/push/pairings/redeem", conditional: nil, timeout: .seconds(10), expects: .json),
    Shape(name: "device register", endpoint: .deviceRegister(body: Data("{}".utf8), credential: TestCredential.a),
          operation: .deviceRegister, method: .put, path: "/api/push/device", conditional: nil,
          timeout: .seconds(10), expects: .json),
    Shape(name: "device remove", endpoint: .deviceRemove(credential: TestCredential.a), operation: .deviceRemove,
          method: .delete, path: "/api/push/device", conditional: nil, timeout: .seconds(10), expects: .none),
  ]

  static var readShapes: [Shape] { shapes.filter { $0.method == .get } }

  @Test("Each factory describes its operation, path, conditionality, timeout and media type",
        arguments: shapes)
  func factoryShape(_ shape: Shape) throws {
    let e = shape.endpoint
    #expect(e.operation == shape.operation)
    #expect(e.method == shape.method)
    #expect(e.conditionalView == shape.conditional)
    #expect(e.timeout == shape.timeout)
    #expect(e.expects == shape.expects)
    #expect(e.query.isEmpty)
    let url = try #require(e.url(relativeTo: ClientTestSupport.base))
    #expect(url.absoluteString == "https://pulse.example.com" + shape.path)
  }

  struct Example: CustomStringConvertible, Sendable {
    let endpoint: Endpoint
    let base: String
    let url: String
    var description: String { url }
  }

  static let examples: [Example] = [
    Example(endpoint: .view(.overview), base: "https://pulse.example.com",
            url: "https://pulse.example.com/api/overview"),
    Example(endpoint: .targetHistory(drilldownID: "web/api", query: .known(.hostCPUUtilization), range: .h24),
            base: "https://pulse.example.com",
            url: "https://pulse.example.com/api/history/target/web%2Fapi/host.cpu.utilization?range=24h"),
    Example(endpoint: .checkHistory(endpoint: "edge / ingress", range: nil), base: "https://pulse.example.com",
            url: "https://pulse.example.com/api/history/checks/edge%20%2F%20ingress"),
    Example(endpoint: .estateHistory(.unknown("x.y"), range: .d7), base: "https://pulse.example.com",
            url: "https://pulse.example.com/api/history/estate/x.y?range=7d"),
    Example(endpoint: .alertHistory(range: nil), base: "https://pulse.example.com/pulse",
            url: "https://pulse.example.com/pulse/api/history/alerts"),
  ]

  @Test("Every documented example URL is produced exactly", arguments: examples)
  func exampleURL(_ example: Example) throws {
    let base = try #require(URL(string: example.base))
    #expect(example.endpoint.url(relativeTo: base)?.absoluteString == example.url)
  }

  @Test("A trailing slash, query and fragment on the base are dropped; the path prefix is kept")
  func baseIsCleaned() throws {
    let base = try #require(URL(string: "https://pulse.example.com/pulse/?x=1#frag"))
    #expect(Endpoint.events(lastEventID: nil).url(relativeTo: base)?.absoluteString
            == "https://pulse.example.com/pulse/api/events")
  }

  @Test("Parameters are encoded with the unreserved set only")
  func parameterEncoding() throws {
    #expect(Endpoint.encodeComponent("web/api") == "web%2Fapi")
    #expect(Endpoint.encodeComponent("a%2Fb") == "a%252Fb")
    #expect(Endpoint.encodeComponent("a?b#c:d") == "a%3Fb%23c%3Ad")
    #expect(Endpoint.encodeComponent("A-z_0.9~") == "A-z_0.9~")
    let e = Endpoint.checkHistory(endpoint: "café", range: nil)
    #expect(e.url(relativeTo: ClientTestSupport.base)?.absoluteString
            == "https://pulse.example.com/api/history/checks/caf%C3%A9")
  }

  @Test("A nil range adds no query; a range adds exactly one range item")
  func rangeQuery() throws {
    let none = try #require(Endpoint.alertHistory(range: nil).url(relativeTo: ClientTestSupport.base))
    #expect(!none.absoluteString.contains("?"))
    let some = Endpoint.alertHistory(range: .h6)
    #expect(some.query == [URLQueryItem(name: "range", value: "6h")])
    #expect(some.url(relativeTo: ClientTestSupport.base)?.absoluteString
            == "https://pulse.example.com/api/history/alerts?range=6h")
  }

  @Test("Only the session request carries the client announcement")
  func announcementOnlyOnSession() throws {
    let session = try #require(Endpoint.session(announcing: .current)
      .urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(session.value(forHTTPHeaderField: "X-Pulse-Client") == "ios")
    #expect(session.value(forHTTPHeaderField: "X-Pulse-Contract") == "1.0")
    #expect(session.timeoutInterval == 8)
    for shape in Self.shapes where shape.operation != .session {
      let r = try #require(shape.endpoint.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
      #expect(r.value(forHTTPHeaderField: "X-Pulse-Client") == nil, "\(shape)")
      #expect(r.value(forHTTPHeaderField: "X-Pulse-Contract") == nil, "\(shape)")
    }
  }

  @Test("Requests set the method, Accept, the timeout and no cookies; reads carry no credentials")
  func requestBasics() throws {
    for shape in Self.readShapes {
      let r = try #require(shape.endpoint.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
      #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
    }
    for shape in Self.shapes {
      let r = try #require(shape.endpoint.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
      #expect(r.httpMethod == shape.method.rawValue)
      #expect(r.value(forHTTPHeaderField: "Accept") == shape.expects.accept)
      #expect(r.timeoutInterval == shape.timeout.timeInterval)
      #expect(r.httpShouldHandleCookies == false)
      #expect(r.cachePolicy == .reloadIgnoringLocalCacheData)
      #expect(r.value(forHTTPHeaderField: "Cookie") == nil)
    }
  }

  @Test("If-None-Match is sent only for conditional views")
  func ifNoneMatchOnlyForViews() throws {
    for shape in Self.shapes {
      let r = try #require(shape.endpoint.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: "\"a\""))
      let expected: String? = shape.conditional == nil ? nil : "\"a\""
      #expect(r.value(forHTTPHeaderField: "If-None-Match") == expected, "\(shape)")
    }
  }

  @Test("The events endpoint carries Last-Event-ID only when given")
  func lastEventID() throws {
    let with = try #require(Endpoint.events(lastEventID: "3:41")
      .urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(with.value(forHTTPHeaderField: "Last-Event-ID") == "3:41")
    let without = try #require(Endpoint.events(lastEventID: nil)
      .urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(without.value(forHTTPHeaderField: "Last-Event-ID") == nil)
  }

  @Test("Every read factory has no body, no authorization and the nonPulse auth profile")
  func readsCarryNoWriteFields() {
    for shape in Self.readShapes {
      #expect(shape.endpoint.body == nil, "\(shape)")
      #expect(shape.endpoint.authorization == nil, "\(shape)")
      #expect(shape.endpoint.authFailure == .nonPulse, "\(shape)")
    }
  }

  @Test("Every push factory uses the envelope auth profile and is never conditional")
  func pushFactoriesProfile() throws {
    #expect(Self.pushShapes.count == 3)
    for shape in Self.pushShapes {
      #expect(shape.endpoint.authFailure == .envelope, "\(shape)")
      #expect(shape.endpoint.conditionalView == nil, "\(shape)")
      let r = try #require(shape.endpoint.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: "\"a\""))
      #expect(r.value(forHTTPHeaderField: "If-None-Match") == nil, "\(shape)")
    }
    #expect(Endpoint.pairingRedeem(body: Data("{}".utf8)).authorization == nil)
    let put = try #require(Endpoint.deviceRegister(body: Data("{}".utf8), credential: TestCredential.a)
      .urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(put.value(forHTTPHeaderField: "Authorization")
            == "Bearer " + TestCredential.a.revealForAuthorization())
  }

  @Test("A body endpoint sends the body with Content-Type application/json")
  func bodyIsSent() throws {
    let body = Data(#"{"token":"x"}"#.utf8)
    for endpoint in [Endpoint.pairingRedeem(body: body),
                     Endpoint.deviceRegister(body: body, credential: TestCredential.b)] {
      let r = try #require(endpoint.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
      #expect(r.httpBody == body)
      #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
    }
  }

  @Test("deviceRemove sends no body and no Content-Type, and accepts JSON for its error bodies")
  func removeHasNoBody() throws {
    let e = Endpoint.deviceRemove(credential: TestCredential.a)
    #expect(e.body == nil)
    let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(r.httpBody == nil)
    #expect(r.value(forHTTPHeaderField: "Content-Type") == nil)
    #expect(r.value(forHTTPHeaderField: "Accept") == "application/json")
    #expect(r.value(forHTTPHeaderField: "Authorization")
            == "Bearer " + TestCredential.a.revealForAuthorization())
  }

  @Test("A device endpoint never prints the credential")
  func deviceEndpointRedacted() {
    let raw = TestCredential.a.revealForAuthorization()
    for e in [Endpoint.deviceRegister(body: Data("{}".utf8), credential: TestCredential.a),
              Endpoint.deviceRemove(credential: TestCredential.a)] {
      var dumped = ""
      dump(e, to: &dumped)
      for text in [String(describing: e), String(reflecting: e), dumped] { #expect(!text.contains(raw)) }
    }
  }
}

// MARK: - Mutations, follow and the session device header

extension EndpointTests {
  struct MutationShape: CustomStringConvertible, Sendable {
    let operation: ContractOperation
    let path: String
    var description: String { path }
  }

  static let mutationShapes: [MutationShape] = [
    MutationShape(operation: .acknowledge, path: "/api/mutations/acks"),
    MutationShape(operation: .removeAcknowledgement, path: "/api/mutations/acks/remove"),
    MutationShape(operation: .createSilence, path: "/api/mutations/silences"),
    MutationShape(operation: .expireSilence, path: "/api/mutations/silences/expire"),
  ]

  static let key = IdempotencyKey(validating: String(repeating: "0", count: 32))!

  /// Header names in `r` equal to `name`, case-insensitively.
  static func headerCount(_ r: URLRequest, _ name: String) -> Int {
    (r.allHTTPHeaderFields ?? [:]).keys.filter { $0.caseInsensitiveCompare(name) == .orderedSame }.count
  }

  @Test("Each mutation builder sends POST, its path, one Idempotency-Key, one X-Pulse-Device and no Authorization",
        arguments: mutationShapes)
  func mutationShape(_ shape: MutationShape) throws {
    let body = Data(#"{"fingerprint":"0000000000000000"}"#.utf8)
    let e = Endpoint.mutation(shape.operation, body: body, key: Self.key, credential: TestCredential.a,
                              timeout: .seconds(5))
    #expect(e.operation == shape.operation)
    #expect(e.method == .post)
    #expect(e.authFailure == .envelope)
    #expect(e.authorization == nil)
    #expect(e.conditionalView == nil)
    #expect(e.expects == .json)
    #expect(e.timeout == .seconds(5))
    #expect(e.headers == [Endpoint.idempotencyKeyHeader: Self.key.rawValue])
    let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: "\"a\""))
    #expect(r.url?.absoluteString == "https://pulse.example.com" + shape.path)
    #expect(r.httpMethod == "POST")
    #expect(r.httpBody == body)
    #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
    #expect(Self.headerCount(r, "Idempotency-Key") == 1)
    #expect(r.value(forHTTPHeaderField: "Idempotency-Key") == Self.key.rawValue)
    #expect(Self.headerCount(r, "X-Pulse-Device") == 1)
    #expect(r.value(forHTTPHeaderField: "X-Pulse-Device") == TestCredential.a.revealForAuthorization())
    #expect(Self.headerCount(r, "Authorization") == 0)
    #expect(r.value(forHTTPHeaderField: "If-None-Match") == nil)
    #expect(r.timeoutInterval == 5)
  }

  @Test("A mutation's timeout is clamped to at least 100 ms", arguments: [
    (Duration.zero, Duration.milliseconds(100)), (.milliseconds(50), .milliseconds(100)),
    (.milliseconds(100), .milliseconds(100)), (.seconds(3), .seconds(3)),
  ])
  func mutationTimeoutFloor(_ given: Duration, _ expected: Duration) throws {
    let e = Endpoint.mutation(.acknowledge, body: Data("{}".utf8), key: Self.key, credential: TestCredential.a,
                              timeout: given)
    #expect(e.timeout == expected)
    #expect(e.timeout >= MutationLimits.minimumRequestTimeout)
    let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(r.timeoutInterval == expected.timeInterval)
  }

  @Test("follow is PUT with Bearer and a percent-encoded fingerprint")
  func followShape() throws {
    let body = Data(#"{"pushToken":"00"}"#.utf8)
    let e = Endpoint.follow(fingerprint: "a/b c", body: body, credential: TestCredential.b)
    #expect(e.operation == .follow)
    #expect(e.method == .put)
    #expect(e.expects == .json)
    #expect(e.authFailure == .envelope)
    #expect(e.timeout == .seconds(10))
    #expect(e.deviceHeader == nil)
    #expect(e.headers.isEmpty)
    let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(r.url?.absoluteString == "https://pulse.example.com/api/push/device/follows/a%2Fb%20c")
    #expect(r.httpMethod == "PUT")
    #expect(r.httpBody == body)
    #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer " + TestCredential.b.revealForAuthorization())
    #expect(Self.headerCount(r, "X-Pulse-Device") == 0)
  }

  @Test("unfollow is DELETE with Bearer, no body and the .none media type")
  func unfollowShape() throws {
    let e = Endpoint.unfollow(fingerprint: "0000000000000000", credential: TestCredential.a)
    #expect(e.operation == .unfollow)
    #expect(e.method == .delete)
    #expect(e.expects == .none)
    #expect(e.body == nil)
    #expect(e.authFailure == .envelope)
    #expect(e.deviceHeader == nil)
    let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(r.url?.absoluteString == "https://pulse.example.com/api/push/device/follows/0000000000000000")
    #expect(r.httpMethod == "DELETE")
    #expect(r.value(forHTTPHeaderField: "Content-Type") == nil)
    #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer " + TestCredential.a.revealForAuthorization())
  }

  @Test("session(announcing:credential: nil) equals session(announcing:)")
  func sessionWithoutCredential() {
    #expect(Endpoint.session(announcing: .current, credential: nil) == Endpoint.session(announcing: .current))
  }

  @Test("session(announcing:credential:) adds exactly one X-Pulse-Device and keeps the read profile")
  func sessionWithCredential() throws {
    let base = Endpoint.session(announcing: .current)
    let e = Endpoint.session(announcing: .current, credential: TestCredential.a)
    #expect(e != base)
    #expect(e.headers == base.headers)
    #expect(e.authFailure == .nonPulse)
    #expect(e.authorization == nil)
    #expect(e.method == .get)
    #expect(e.timeout == base.timeout)
    let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(Self.headerCount(r, "X-Pulse-Device") == 1)
    #expect(r.value(forHTTPHeaderField: "X-Pulse-Device") == TestCredential.a.revealForAuthorization())
    #expect(Self.headerCount(r, "Authorization") == 0)
  }

  @Test("A credential in headers is overridden: X-Pulse-Device is set last, exactly once")
  func deviceHeaderSetLast() throws {
    let e = Endpoint(operation: .acknowledge, method: .post, path: [.literal("x")], query: [], conditionalView: nil,
                     timeout: .seconds(1), expects: .json, headers: ["x-pulse-device": "spoofed"],
                     deviceHeader: DeviceHeaderAuthorization(TestCredential.a))
    let r = try #require(e.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
    #expect(Self.headerCount(r, "X-Pulse-Device") == 1)
    #expect(r.value(forHTTPHeaderField: "X-Pulse-Device") == TestCredential.a.revealForAuthorization())
  }
}
