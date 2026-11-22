import Foundation
import PulseKit
import Testing
@testable import PulseMock

@Suite("Mock caching headers and conditional requests", .tags(.fixtures), .timeLimit(.minutes(1)))
struct CachingTests {
  typealias S = MockTestSupport

  static let views = ["/api/overview", "/api/alerts", "/api/estate", "/api/timeline"]

  @Test("A current view carries a strong ETag and its headers in order", arguments: views)
  func viewHeaders(_ target: String) throws {
    let response = try S.respond(target)
    #expect(response.status == 200)
    #expect(response.headers.map(\.0) == ["Content-Type", "ETag", "Cache-Control", "Vary"])
    #expect(response.header("Cache-Control") == "private, no-cache")
    #expect(response.header("Vary") == "Accept-Encoding")
    let tag = try #require(response.header("ETag"))
    #expect(tag.hasPrefix("\"") && tag.hasSuffix("\"") && !tag.hasPrefix("W/"))
  }

  @Test("If-None-Match equal, W/-prefixed, * or in a list answers 304 without a body", arguments: views)
  func notModified(_ target: String) throws {
    let tag = try #require(try S.respond(target).header("ETag"))
    for header in [tag, "W/" + tag, "*", "\"other\", " + tag, " W/\(tag) "] {
      let response = try S.respond(target, headers: ["If-None-Match: \(header)"])
      #expect(response.status == 304, "If-None-Match: \(header)")
      #expect(response.body.isEmpty)
      #expect(response.headers.map(\.0) == ["ETag", "Cache-Control", "Vary"])
      #expect(response.header("ETag") == tag)
      #expect(!String(decoding: response.serialized(keepAlive: true), as: UTF8.self).contains("Content-Length"))
    }
  }

  @Test("A mismatched If-None-Match answers 200", arguments: views)
  func mismatch(_ target: String) throws {
    let response = try S.respond(target, headers: ["If-None-Match: \"0000000000000000-000000000000\""])
    #expect(response.status == 200)
    #expect(!response.body.isEmpty)
  }

  @Test("History never carries an ETag and ignores If-None-Match", arguments: [
    "/api/history/estate/estate.liveness", "/api/history/target/host-1/host.cpu.utilization",
    "/api/history/alerts", "/api/history/checks/web",
  ])
  func historyHasNoETag(_ target: String) throws {
    let response = try S.respond(target, headers: ["If-None-Match: *"])
    #expect(response.status == 200)
    #expect(response.header("ETag") == nil)
    #expect(response.headers.map(\.0) == ["Content-Type", "Cache-Control"])
    #expect(response.header("Cache-Control") == "private, no-cache")
  }

  @Test("Session is private, no-store and has no ETag")
  func sessionHeaders() throws {
    let response = try S.respond("/api/session", headers: ["If-None-Match: *"])
    #expect(response.status == 200)
    #expect(response.headers.map(\.0) == ["Content-Type", "Cache-Control"])
    #expect(response.header("Cache-Control") == "private, no-store")
  }

  @Test("The ETag is the body hash and the view identity's last 12 characters")
  func etagFormula() throws {
    let ticks = try S.initialTicks()
    let body = try S.fixture(.overview, .response, "typical")
    let identity = try #require(ticks.current.identities["overview"])
    #expect(etag(body: body, view: .overview, ticks: ticks)
      == "\"" + hex16(fnv1a64(body)) + "-" + identity.suffix(12) + "\"")
    #expect(hex16(fnv1a64(Data())) == "cbf29ce484222325")
    #expect(hex16(fnv1a64(Data("a".utf8))) == "af63dc4c8601ec8c")
  }

  @Test("emitTick(changing: [.overview]) changes overview's ETag over the wire, not alerts'", .tags(.loopback))
  func emitTickChangesOneETag() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let overview = try await S.get(server, "/api/overview").header("ETag")
    let alerts = try await S.get(server, "/api/alerts").header("ETag")
    let cached = try await S.get(server, "/api/overview", headers: ["If-None-Match: \(overview ?? "")"])
    #expect(cached.status == 304)
    #expect(cached.header("Content-Length") == nil)
    #expect(cached.body.isEmpty)

    server.emitTick(changing: [.overview])
    let overviewAfter = try await S.get(server, "/api/overview", headers: ["If-None-Match: \(overview ?? "")"])
    #expect(overviewAfter.status == 200)
    #expect(overviewAfter.header("ETag") != overview)
    #expect(try await S.get(server, "/api/alerts").header("ETag") == alerts)
    await server.stop()
  }
}
