import Foundation
import PulseKit
import Testing
@testable import PulseMock

@Suite("Mock router", .tags(.fixtures))
struct MockRouterTests {
  typealias S = MockTestSupport

  static let typicalRoutes: [(String, ContractOperation)] = [
    ("/api/session", .session),
    ("/api/overview", .overview),
    ("/api/alerts", .alerts),
    ("/api/estate", .estate),
    ("/api/timeline", .timeline),
    ("/api/history/estate/estate.liveness?range=24h", .estateHistory),
    ("/api/history/target/host-1/host.cpu.utilization", .targetHistory),
    ("/api/history/alerts?range=1h", .alertHistory),
    ("/api/history/checks/web?range=7d", .checkHistory),
  ]

  @Test("Every read route serves the bytes of its typical fixture exactly", arguments: typicalRoutes)
  func typicalBodies(_ target: String, _ operation: ContractOperation) throws {
    let response = try S.respond(target)
    #expect(response.status == 200)
    #expect(response.body == (try S.fixture(operation, .response, "typical")))
    #expect(response.header("Content-Type") == "application/json; charset=utf-8")
    let request = try S.request(target)
    #expect((try? MockRouter.match(request).get())?.operation == operation)
  }

  @Test("The stream route opens a stream")
  func eventsRoute() throws {
    let request = try S.request("/api/events")
    #expect(try MockRouter.match(request).get() == .events)
    let reply = MockRouter.reply(
      to: request, route: MockRouter.match(request), condition: .normal, fixtures: try S.fixtures(),
      playback: try S.playback(), ticks: try S.initialTicks())
    guard case .stream(let prelude, let heartbeats) = reply else {
      Issue.record("expected a stream")
      return
    }
    #expect(!prelude.isEmpty)
    #expect(heartbeats)
  }

  @Test("An encoded slash stays inside one parameter")
  func encodedSlash() throws {
    #expect(try MockRouter.match(S.request("/api/history/checks/a%2Fb")).get() == .checkHistory(endpoint: "a/b", range: nil))
    #expect(try MockRouter.match(S.request("/api/history/target/x%2Fy/host.cpu.utilization")).get()
      == .targetHistory(drilldownID: "x/y", queryID: "host.cpu.utilization", range: nil))
    #expect(try MockRouter.match(S.request("/api/history/estate/estate.liveness?range=6h")).get()
      == .estateHistory(queryID: "estate.liveness", range: "6h"))
    #expect(try S.respond("/api/history/checks/a%2Fb").status == 200)
  }

  static let invalidQueries: [(String, ContractOperation)] = [
    ("/api/history/alerts?range=2h", .alertHistory),
    ("/api/history/alerts?foo=1", .alertHistory),
    ("/api/history/alerts?range=1h&range=6h", .alertHistory),
    ("/api/history/checks/web?range=2h", .checkHistory),
    ("/api/history/estate/estate.liveness?foo=1", .estateHistory),
    ("/api/history/target/host-1/host.cpu.utilization?range=1h&range=6h", .targetHistory),
    ("/api/history/alerts?" + String(repeating: "r", count: 2_049), .alertHistory),
  ]

  @Test("An invalid history query answers 400 with the operation's invalid-request fixture", arguments: invalidQueries)
  func invalidQuery(_ target: String, _ operation: ContractOperation) throws {
    #expect(try MockRouter.match(S.request(target)) == .failure(.invalidQuery(operation)))
    let response = try S.respond(target)
    #expect(response.status == 400)
    #expect(response.body == (try S.fixture(operation, .error, "error-invalid-request")))
    #expect(response.header("Cache-Control") == "no-store")
  }

  static let invalidParameters: [(String, ContractOperation)] = [
    ("/api/history/checks/" + String(repeating: "e", count: 513), .checkHistory),
    ("/api/history/checks/a%00b", .checkHistory),
    ("/api/history/checks/%zz", .checkHistory),
    ("/api/history/checks/", .checkHistory),
    ("/api/history/target/%0A/host.cpu.utilization", .targetHistory),
  ]

  @Test("An invalid path parameter answers 400 invalid-request", arguments: invalidParameters)
  func invalidParameter(_ target: String, _ operation: ContractOperation) throws {
    #expect(try MockRouter.match(S.request(target)) == .failure(.invalidParameter(operation)))
    let response = try S.respond(target)
    #expect(response.status == 400)
    #expect(response.body == (try S.fixture(operation, .error, "error-invalid-request")))
  }

  @Test("A 512-byte parameter is accepted")
  func longestParameter() throws {
    let endpoint = String(repeating: "e", count: 512)
    #expect(try MockRouter.match(S.request("/api/history/checks/" + endpoint)).get()
      == .checkHistory(endpoint: endpoint, range: nil))
  }

  @Test("An unknown queryId answers 404 query-not-found", arguments: [
    ("/api/history/estate/host.cpu.utilization", ContractOperation.estateHistory),
    ("/api/history/target/host-1/alerts.firing", .targetHistory),
  ])
  func unknownQueryID(_ target: String, _ operation: ContractOperation) throws {
    #expect(try MockRouter.match(S.request(target)) == .failure(.unknownQueryID(operation)))
    let response = try S.respond(target)
    #expect(response.status == 404)
    #expect(response.body == (try S.fixture(operation, .error, "error-query-not-found")))
  }

  @Test("An unrouted path answers 404 api-not-found", arguments: [
    "/api/nope", "/api/overview/", "/", "/api", "/other/session", "/api/history/estate", "/api/history/alerts/x",
  ])
  func unknownPath(_ target: String) throws {
    #expect(try MockRouter.match(S.request(target)) == .failure(.unknownPath))
    let response = try S.respond(target)
    #expect(response.status == 404)
    #expect(response.body == (try S.fixture(.anyAPI, .error, "api-not-found")))
  }

  @Test("Views and session ignore the query")
  func viewsIgnoreQuery() throws {
    #expect(try MockRouter.match(S.request("/api/overview?foo=1&foo=2")).get() == .overview)
    #expect(try MockRouter.match(S.request("/api/session?x=y")).get() == .session)
  }

  @Test("A method other than GET answers 405 with Allow: GET and no body", arguments: ["POST", "PUT", "DELETE", "HEAD"])
  func methodNotAllowed(_ method: String) throws {
    let response = try S.respond("/api/overview", method: method)
    #expect(response.status == 405)
    #expect(response.header("Allow") == "GET")
    #expect(response.body.isEmpty)
  }

  @Test("A rejection names the operation it was addressed to")
  func rejectionOperation() {
    #expect(RouteRejection.unknownPath.operation == nil)
    #expect(RouteRejection.invalidQuery(.alertHistory).operation == .alertHistory)
    #expect(RouteRejection.unknownQueryID(.estateHistory).operation == .estateHistory)
  }
}
