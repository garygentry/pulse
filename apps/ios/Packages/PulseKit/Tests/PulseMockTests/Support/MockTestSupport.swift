import Foundation
import PulseKit
@testable import PulseMock

/// Shared helpers for PulseMockTests.
enum MockTestSupport {
  /// Fast timings for tests: 100 ms heartbeats, everything else at its default.
  static let fast = MockServer.Configuration(heartbeatInterval: .milliseconds(100))
  /// Heartbeats far enough apart that none arrives during a test.
  static let quiet = MockServer.Configuration(heartbeatInterval: .seconds(3600))

  static func catalog() throws -> FixtureCatalog { try FixtureCatalog.locate() }

  static func fixtures() throws -> MockFixtureSet {
    try MockFixtureSet.load(from: catalog(), transcriptScenario: "stream-typical")
  }

  static func playback(retryOverride: Int? = nil) throws -> SSEPlayback {
    try SSEPlayback(transcript: fixtures().transcript, retryOverride: retryOverride)
  }

  static func initialTicks() throws -> TickState {
    let initial = try playback().initialTick
    return TickState(current: initial, emitted: 0, template: initial.data)
  }

  /// The bytes of the single index entry for `(operation, kind, scenario)`.
  static func fixture(_ operation: ContractOperation, _ kind: FixtureKind, _ scenario: String) throws -> Data {
    let catalog = try catalog()
    return try catalog.data(for: catalog.entry(operation: operation.rawValue, kind: kind, scenario: scenario))
  }

  /// Parses a request head from text (`\r\n` line ends added).
  static func request(_ target: String, method: String = "GET", headers: [String] = []) throws -> HTTPRequest {
    var parser = HTTPParser(maxHeaderBytes: 16_384)
    let lines = ["\(method) \(target) HTTP/1.1", "Host: 127.0.0.1"] + headers
    parser.append(Data((lines.joined(separator: "\r\n") + "\r\n\r\n").utf8))
    guard let request = try parser.next() else { throw RawHTTPError(description: "incomplete request") }
    return request
  }

  /// The router's reply as a plain response; throws for a stream.
  static func respond(
    _ target: String, method: String = "GET", headers: [String] = [], condition: MockCondition = .normal,
    ticks: TickState? = nil
  ) throws -> HTTPResponse {
    let request = try request(target, method: method, headers: headers)
    let reply = MockRouter.reply(
      to: request, route: MockRouter.match(request), condition: condition, fixtures: try fixtures(),
      playback: try playback(), ticks: try ticks ?? initialTicks())
    guard case .response(let response) = reply else { throw RawHTTPError(description: "\(target) opened a stream") }
    return response
  }

  /// One `GET` over a fresh loopback connection with `Connection: close`.
  static func get(
    _ server: MockServer, _ target: String, headers: [String] = [], method: String = "GET"
  ) async throws -> RawHTTPClient.Response {
    let client = try await RawHTTPClient.connect(port: server.port)
    defer { client.cancel() }
    client.get(target, headers: headers + ["Connection: close"], method: method)
    return try await client.readResponse()
  }

  /// Opens `/api/events` and waits for the response head.
  static func openStream(_ server: MockServer, headers: [String] = []) async throws -> RawHTTPClient {
    let client = try await RawHTTPClient.connect(port: server.port)
    client.get("/api/events", headers: headers)
    _ = try await client.readHead()
    return client
  }

  /// A temporary `contract/` directory whose index omits entries matching `drop`; fixtures are symlinked in place.
  static func contractCopy(dropping drop: (FixtureEntry) -> Bool) throws -> URL {
    let real = try catalog().resolvedRoot
    let dir = FileManager.default.temporaryDirectory.appending(path: "pulse-mock-contract-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(
      at: dir.appending(path: "fixtures"), withDestinationURL: real.appending(path: "fixtures"))
    var object = try JSONSerialization.jsonObject(with: Data(contentsOf: real.appending(path: "index.json")))
      as? [String: Any] ?? [:]
    let entries = try catalog().entries()
    let raw = object["fixtures"] as? [Any] ?? []
    object["fixtures"] = zip(raw, entries).filter { !drop($0.1) }.map(\.0)
    try JSONSerialization.data(withJSONObject: object).write(to: dir.appending(path: "index.json"))
    return dir
  }
}
