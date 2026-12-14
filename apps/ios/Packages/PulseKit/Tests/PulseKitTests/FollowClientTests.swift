import Foundation
import Testing
import PulseTestSupport
import PulseMock
@testable import PulseKit

/// `follow` and `unfollow` of `PulseClient` against `StubURLProtocol` hosts, and `FollowRefusal` over their errors.
@Suite("PulseClient follow calls", .timeLimit(.minutes(1)))
struct FollowClientTests {
  static let fingerprint = "0000000000000001"
  static let token = String(repeating: "0", count: 64)
  /// 2026-01-01T00:00:00.250Z.
  static let startedAt = Date(timeIntervalSince1970: 1_767_225_600.25)

  static func entry(_ group: String, _ scenario: String) throws -> FixtureEntry {
    try #require(try ContractFixtures.entries().first { $0.group == group && $0.scenario == scenario })
  }

  static func data(_ entry: FixtureEntry) throws -> Data { try FixtureCatalog.locate().data(for: entry) }

  static func follow(_ client: PulseClient, token: String = token) async throws(PulseError) -> FollowResult {
    try await client.follow(fingerprint: fingerprint, activityToken: token, startedAt: startedAt,
                            credential: TestCredential.a)
  }

  @Test("follow PUTs the token and a fractional-second UTC startedAt with Bearer, and decodes the result")
  func followRequestShape() async throws {
    let entry = try Self.entry("push-follow", "followed")
    let data = try Self.data(entry)
    let stub = StubClient([.json(try #require(entry.status), data)])
    let result = try await Self.follow(stub.client)
    #expect(result == (try JSONDecoder().decode(FollowResult.self, from: data)))

    #expect(stub.host.requests.count == 1)
    let r = try #require(stub.host.requests.first)
    #expect(r.method == "PUT")
    #expect(r.url.path == "/api/push/device/follows/\(Self.fingerprint)")
    #expect(r.header("Authorization") == "Bearer " + TestCredential.a.revealForAuthorization())
    #expect(r.header("Content-Type") == "application/json")
    let sent = try #require(r.body)
    let object = try #require(try JSONSerialization.jsonObject(with: sent) as? [String: String])
    #expect(Set(object.keys) == ["activityToken", "startedAt"])
    #expect(object["activityToken"] == Self.token)
    #expect(object["startedAt"] == "2026-01-01T00:00:00.250Z")
  }

  @Test("startedAt is UTC with fractional seconds whatever the time zone")
  func startedAtShape() async throws {
    let stub = StubClient([.json(200, try Self.data(try Self.entry("push-follow", "followed")))])
    _ = try await Self.follow(stub.client)
    let body = try JSONDecoder().decode(FollowBody.self, from: try #require(stub.host.requests.first?.body))
    #expect(body.startedAt.wholeMatch(of: #/\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\.\d{3}Z/#) != nil)
  }

  @Test("An invalid activity token or fingerprint throws the synthesised 400 and sends nothing",
        arguments: [String(repeating: "0", count: 63), String(repeating: "A", count: 64),
                    String(repeating: "0", count: 201), ""])
  func invalidToken(_ token: String) async throws {
    let stub = StubClient([])
    let expected = PulseError.server(status: 400, code: .known(.invalidRequest), message: "", retryAfter: nil,
                                     reason: "invalid-body")
    await #expect(throws: expected) { _ = try await Self.follow(stub.client, token: token) }
    await #expect(throws: expected) {
      _ = try await stub.client.follow(fingerprint: "", activityToken: Self.token, startedAt: Self.startedAt,
                                       credential: TestCredential.a)
    }
    await #expect(throws: expected) { try await stub.client.unfollow(fingerprint: "", credential: TestCredential.a) }
    #expect(FollowRefusal(expected) == .rejected)
    #expect(stub.host.requests.isEmpty)
    #expect(stub.host.unscriptedRequestCount == 0)
  }

  @Test("unfollow DELETEs with Bearer and succeeds on 204")
  func unfollowShape() async throws {
    let stub = StubClient([.respond(status: 204)])
    try await stub.client.unfollow(fingerprint: Self.fingerprint, credential: TestCredential.b)
    let r = try #require(stub.host.requests.first)
    #expect(r.method == "DELETE")
    #expect(r.url.path == "/api/push/device/follows/\(Self.fingerprint)")
    #expect(r.body == nil || r.body?.isEmpty == true)
    #expect(r.header("Authorization") == "Bearer " + TestCredential.b.revealForAuthorization())
  }

  @Test("unfollow 401 envelope is .server(401) and FollowRefusal.unauthorized")
  func unfollowUnauthorized() async throws {
    let entry = try Self.entry("push-unfollow", "unauthorized")
    let stub = StubClient([.json(try #require(entry.status), try Self.data(entry))])
    do {
      try await stub.client.unfollow(fingerprint: Self.fingerprint, credential: TestCredential.a)
      Issue.record("expected a refusal")
    } catch let error as PulseError {
      #expect(FollowRefusal(error) == .unauthorized)
    }
  }

  @Test("FollowRefusal maps each push-follow error fixture", arguments: [
    ("follow-limit", FollowRefusal.limitReached), ("alert-not-found", .alertNotFound),
    ("unauthorized", .unauthorized), ("push-unavailable", .unavailable),
    ("invalid-request", .rejected), ("payload-too-large", .rejected),
  ])
  func refusalFixtures(_ scenario: String, _ expected: FollowRefusal) async throws {
    let entry = try Self.entry("push-follow", scenario)
    let stub = StubClient([.json(try #require(entry.status), try Self.data(entry))])
    do {
      _ = try await Self.follow(stub.client)
      Issue.record("expected a refusal")
    } catch let error as PulseError {
      guard case .server(let status, _, _, _, _) = error else { Issue.record("expected .server, got \(error)"); return }
      #expect(status == entry.status)
      #expect(FollowRefusal(error) == expected)
    }
  }

  @Test("Every push-follow error fixture is covered by the mapping case")
  func everyErrorFixtureCovered() throws {
    let scenarios = Set(try ContractFixtures.entries()
      .filter { $0.group == "push-follow" && $0.kind.known == .error }.map(\.scenario))
    #expect(scenarios == ["follow-limit", "alert-not-found", "unauthorized", "push-unavailable", "invalid-request",
                          "payload-too-large"])
  }

  @Test("A 405 METHOD_NOT_ALLOWED envelope is FollowRefusal.unavailable")
  func methodNotAllowed() async throws {
    let body = Data(#"{"code":"METHOD_NOT_ALLOWED","message":"Method not allowed."}"#.utf8)
    let stub = StubClient([.json(405, body)])
    do {
      _ = try await Self.follow(stub.client)
      Issue.record("expected a refusal")
    } catch let error as PulseError {
      #expect(FollowRefusal(error) == .unavailable)
    }
  }

  @Test("A transport failure is FollowRefusal.transport, with no retry")
  func transport() async throws {
    let stub = StubClient([.fail(.timedOut), .fail(.cannotConnectToHost)])
    do {
      _ = try await Self.follow(stub.client)
      Issue.record("expected a failure")
    } catch let error as PulseError {
      #expect(error == .timeout)
      #expect(FollowRefusal(error) == .transport)
    }
    #expect(stub.host.requests.count == 1)
    do {
      try await stub.client.unfollow(fingerprint: Self.fingerprint, credential: TestCredential.a)
      Issue.record("expected a failure")
    } catch let error as PulseError {
      #expect(FollowRefusal(error) == .transport)
    }
  }
}
