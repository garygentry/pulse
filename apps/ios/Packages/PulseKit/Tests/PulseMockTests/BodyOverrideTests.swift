import Foundation
import PulseKit
import Testing
@testable import PulseMock

/// `MockServer.overrideBody(_:for:)`.
@Suite("Mock body override", .tags(.fixtures, .loopback), .timeLimit(.minutes(1)))
struct BodyOverrideTests {
  typealias S = MockTestSupport

  /// The typical alerts body with its first alert removed, built through `FixtureCatalog` and `JSONSerialization`.
  static func editedAlerts() throws -> Data {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.alerts.rawValue, kind: .response, scenario: "typical")
    var object = try #require(try JSONSerialization.jsonObject(with: catalog.data(for: entry)) as? [String: Any])
    var alerts = try #require(object["alerts"] as? [[String: Any]])
    alerts.removeFirst()
    object["alerts"] = alerts
    return try JSONSerialization.data(withJSONObject: object)
  }

  /// Opens a stream and waits until the first-connect prelude has arrived.
  func openStreamWithPrelude(_ server: MockServer) async throws -> RawHTTPClient {
    let stream = try await S.openStream(server)
    let playback = try S.playback()
    let prelude = String(decoding: ([playback.retryBlock] + playback.blocks).reduce(Data(), +), as: UTF8.self)
    #expect(await stream.waitForStream { payload, _ in payload == prelude })
    return stream
  }

  @Test("An override is served 200 JSON with a new ETag")
  func overrideServesBody() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let oldTag = try #require(try await S.get(server, "/api/alerts").header("ETag"))
    let edited = try Self.editedAlerts()
    try await server.overrideBody(edited, for: .alerts)
    let response = try await S.get(server, "/api/alerts")
    #expect(response.status == 200)
    #expect(response.header("Content-Type") == "application/json; charset=utf-8")
    #expect(response.body == edited)
    #expect(response.header("ETag") != oldTag)
    let revalidated = try await S.get(server, "/api/alerts", headers: ["If-None-Match: \(oldTag)"])
    #expect(revalidated.status == 200)
    #expect(revalidated.body == edited)
    await server.stop()
  }

  @Test("An override publishes one tick changing only the alerts identity, written to an open stream")
  func overrideBumpsIdentityOnce() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let stream = try await openStreamWithPrelude(server)
    let before = server.currentTick
    try await server.overrideBody(try Self.editedAlerts(), for: .alerts)
    let after = server.currentTick
    #expect(after.seq == before.seq + 1)
    let changed = Set(after.identities.keys.filter { after.identities[$0] != before.identities[$0] })
    #expect(changed == ["alerts"])
    let id = after.id
    #expect(await stream.waitForStream { payload, _ in payload.contains("id: \(id)\n") })
    stream.cancel()
    await server.stop()
  }

  @Test("Clearing restores the selection if any, else typical, and bumps identity each time")
  func nilClearsToSelectionOrTypical() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let typical = try S.fixture(.alerts, .response, "typical")
    let empty = try S.fixture(.alerts, .response, "empty")
    let edited = try Self.editedAlerts()

    try await server.overrideBody(edited, for: .alerts)
    let seq = server.currentTick.seq
    try await server.overrideBody(nil, for: .alerts)
    #expect(server.currentTick.seq == seq + 1)
    #expect(try await S.get(server, "/api/alerts").body == typical)

    try await server.select(scenario: "empty", for: .alerts)
    try await server.overrideBody(edited, for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == edited)
    let seq2 = server.currentTick.seq
    try await server.overrideBody(nil, for: .alerts)
    #expect(server.currentTick.seq == seq2 + 1)
    #expect(try await S.get(server, "/api/alerts").body == empty)
    await server.stop()
  }

  @Test("A later select clears the override")
  func selectClearsOverride() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.overrideBody(try Self.editedAlerts(), for: .alerts)
    try await server.select(scenario: "max-size", for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == (try S.fixture(.alerts, .response, "max-size")))
    await server.stop()
  }

  @Test("A history override is served 200 without an ETag and emits no tick")
  func historyOverrideNoETag() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let seq = server.currentTick.seq
    let body = try S.fixture(.alertHistory, .response, "empty")
    try await server.overrideBody(body, for: .historyAlerts)
    let response = try await S.get(server, "/api/history/alerts")
    #expect(response.status == 200)
    #expect(response.header("ETag") == nil)
    #expect(response.header("Cache-Control") == "private, no-cache")
    #expect(response.body == body)
    #expect(server.currentTick.seq == seq)
    await server.stop()
  }

  @Test("A malformed body is served verbatim")
  func malformedBodyServedVerbatim() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.overrideBody(Data("{".utf8), for: .alerts)
    let response = try await S.get(server, "/api/alerts")
    #expect(response.status == 200)
    #expect(response.body == Data("{".utf8))
    await server.stop()
  }

  @Test("Under .silent no tick reaches the stream; the GET still gets the override", .tags(.realTime))
  func overrideUnderSilent() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    try await server.apply(.silent)
    let stream = try await S.openStream(server)
    let headLength = try #require(RawHTTPClient.headEnd(stream.received))
    let edited = try Self.editedAlerts()
    try await server.overrideBody(edited, for: .alerts)
    let gotBytes = await stream.wait(timeout: .milliseconds(500)) { data, closed in data.count > headLength || closed }
    #expect(!gotBytes)
    #expect(try await S.get(server, "/api/alerts").body == edited)
    try await server.apply(.normal)
    let tick = server.emitTick()
    let id = tick.id
    #expect(await stream.waitForStream { payload, _ in payload.contains("id: \(id)\n") })
    stream.cancel()
    await server.stop()
  }

  @Test("Both methods behave the same through any MockControlling")
  func protocolDrivesBoth() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let mock: any MockControlling = server
    try await mock.select(scenario: "empty", for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == (try S.fixture(.alerts, .response, "empty")))
    let edited = try Self.editedAlerts()
    try await mock.overrideBody(edited, for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == edited)
    try await mock.overrideBody(nil, for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == (try S.fixture(.alerts, .response, "empty")))
    try await mock.select(scenario: "typical", for: .alerts)
    #expect(try await S.get(server, "/api/alerts").body == (try S.fixture(.alerts, .response, "typical")))
    await server.stop()
  }
}
