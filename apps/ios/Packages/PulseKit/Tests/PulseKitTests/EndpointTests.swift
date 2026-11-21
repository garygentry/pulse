import Foundation
import Testing
@testable import PulseKit

@Suite("Endpoint descriptions and URL building")
struct EndpointTests {
  struct Shape: CustomStringConvertible, Sendable {
    let name: String
    let endpoint: Endpoint
    let operation: ContractOperation
    let path: String
    let conditional: ViewKind?
    let timeout: Duration
    let expects: ExpectedMediaType
    var description: String { name }
  }

  static let shapes: [Shape] = [
    Shape(name: "session", endpoint: .session(announcing: .current), operation: .session, path: "/api/session",
          conditional: nil, timeout: .seconds(8), expects: .json),
    Shape(name: "overview", endpoint: .view(.overview), operation: .overview, path: "/api/overview",
          conditional: .overview, timeout: .seconds(15), expects: .json),
    Shape(name: "alerts", endpoint: .view(.alerts), operation: .alerts, path: "/api/alerts",
          conditional: .alerts, timeout: .seconds(15), expects: .json),
    Shape(name: "estate", endpoint: .view(.estate), operation: .estate, path: "/api/estate",
          conditional: .estate, timeout: .seconds(15), expects: .json),
    Shape(name: "timeline", endpoint: .view(.timeline), operation: .timeline, path: "/api/timeline",
          conditional: .timeline, timeout: .seconds(15), expects: .json),
    Shape(name: "estate history", endpoint: .estateHistory(.known(.estateLiveness), range: nil),
          operation: .estateHistory, path: "/api/history/estate/estate.liveness", conditional: nil,
          timeout: .seconds(15), expects: .json),
    Shape(name: "target history",
          endpoint: .targetHistory(drilldownID: "host-1", query: .known(.hostCPUUtilization), range: nil),
          operation: .targetHistory, path: "/api/history/target/host-1/host.cpu.utilization", conditional: nil,
          timeout: .seconds(15), expects: .json),
    Shape(name: "alert history", endpoint: .alertHistory(range: nil), operation: .alertHistory,
          path: "/api/history/alerts", conditional: nil, timeout: .seconds(15), expects: .json),
    Shape(name: "check history", endpoint: .checkHistory(endpoint: "edge", range: nil), operation: .checkHistory,
          path: "/api/history/checks/edge", conditional: nil, timeout: .seconds(15), expects: .json),
    Shape(name: "events", endpoint: .events(lastEventID: nil), operation: .events, path: "/api/events",
          conditional: nil, timeout: .seconds(60), expects: .eventStream),
  ]

  @Test("Each factory describes its operation, path, conditionality, timeout and media type",
        arguments: shapes)
  func factoryShape(_ shape: Shape) throws {
    let e = shape.endpoint
    #expect(e.operation == shape.operation)
    #expect(e.method == .get)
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

  @Test("Requests set Accept, the timeout, no cookies and no credentials")
  func requestBasics() throws {
    for shape in Self.shapes {
      let r = try #require(shape.endpoint.urlRequest(baseURL: ClientTestSupport.base, ifNoneMatch: nil))
      #expect(r.httpMethod == "GET")
      #expect(r.value(forHTTPHeaderField: "Accept") == shape.expects.rawValue)
      #expect(r.timeoutInterval == shape.timeout.timeInterval)
      #expect(r.httpShouldHandleCookies == false)
      #expect(r.cachePolicy == .reloadIgnoringLocalCacheData)
      #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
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
}
