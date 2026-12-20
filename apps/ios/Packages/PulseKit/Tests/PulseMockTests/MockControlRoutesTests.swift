import Foundation
import PulseKit
import Testing
@testable import PulseMock

@Suite("Mock control route /__mock/writes", .tags(.loopback), .timeLimit(.minutes(1)))
struct MockControlRoutesTests {
  typealias S = MockTestSupport

  static let credential = String(repeating: "A", count: 43)

  static func start(controlRoutes: Bool = true) async throws -> MockServer {
    try await MockServer.start(configuration: .init(
      heartbeatInterval: .seconds(3600), controlRoutes: controlRoutes, pushCapability: true, writes: .available))
  }

  /// One raw request over a fresh loopback connection with `Connection: close`.
  static func call(
    _ server: MockServer, _ method: String, _ target: String, headers: [String] = [], body: String? = nil
  ) async throws -> RawHTTPClient.Response {
    var lines = ["\(method) \(target) HTTP/1.1", "Host: 127.0.0.1"] + headers
    if let body { lines.append("Content-Length: \(body.utf8.count)") }
    lines.append("Connection: close")
    let client = try await RawHTTPClient.connect(port: server.port)
    defer { client.cancel() }
    client.send(lines.joined(separator: "\r\n") + "\r\n\r\n" + (body ?? ""))
    return try await client.readResponse()
  }

  static func control(_ server: MockServer, _ body: String) async throws -> RawHTTPClient.Response {
    try await call(server, "POST", "/__mock/writes", headers: ["Content-Type: application/json"], body: body)
  }

  /// The `device` block of the next session response, sent with `X-Pulse-Device`.
  static func device(_ server: MockServer) async throws -> SessionDevice? {
    let response = try await call(server, "GET", "/api/session", headers: ["X-Pulse-Device: \(credential)"])
    #expect(response.status == 200)
    return try JSONDecoder().decode(SessionPayload.self, from: response.body).device
  }

  static func ack(_ server: MockServer, key: String) async throws -> RawHTTPClient.Response {
    try await call(
      server, "POST", "/api/mutations/acks",
      headers: ["X-Pulse-Device: \(credential)", "Content-Type: application/json", "Idempotency-Key: \(key)"],
      body: #"{"fingerprint":"0000000000000001"}"#)
  }

  // MARK: - Applied modes

  @Test("available answers 204 and the session advertises both writes with no denial")
  func available() async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    #expect(try await Self.control(server, #"{"availability":"denied","reason":"capability-false"}"#).status == 204)
    let response = try await Self.control(server, #"{"availability":"available"}"#)
    #expect(response.status == 204)
    #expect(response.body.isEmpty)
    let device = try #require(try await Self.device(server))
    #expect(device.recognised)
    #expect(device.writes == .init(ack: true, silence: true))
    #expect(device.denial == nil)
    #expect(try await Self.ack(server, key: "key-00000001").status == 200)
  }

  @Test("denied:<code> answers 204 and the session reports that denial with writes off",
        arguments: DeviceWriteDenialCode.allCases)
  func denied(code: DeviceWriteDenialCode) async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    let response = try await Self.control(server, #"{"availability":"denied","reason":"\#(code.rawValue)"}"#)
    #expect(response.status == 204)
    let device = try #require(try await Self.device(server))
    #expect(device.denial == .known(code))
    #expect(device.writes == .init(ack: false, silence: false))
    #expect(device.recognised == !(code == .deviceUnrecognised || code == .pushInactive))
    // A phone write is refused too.
    #expect(try await Self.ack(server, key: "key-00000001").status != 200)
  }

  @Test("omit-device answers 204 and the session omits device while X-Pulse-Device is sent; available restores it")
  func omitDevice() async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    #expect(try await Self.control(server, #"{"availability":"omit-device"}"#).status == 204)
    #expect(try await Self.device(server) == nil)
    let session = try await Self.call(server, "GET", "/api/session", headers: ["X-Pulse-Device: \(Self.credential)"])
    let payload = try JSONDecoder().decode(SessionPayload.self, from: session.body)
    #expect(payload.contract?.capabilities.contains(KnownCapability.writes) == true, "writes stays advertised")
    #expect(try await Self.control(server, #"{"availability":"available"}"#).status == 204)
    #expect(try await Self.device(server)?.denial == nil)
    #expect(try await Self.device(server) != nil)
  }

  @Test("setDeviceBlockOmitted toggles the device block directly")
  func setterOmits() async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    let control: any MockControlling = server
    try await control.setDeviceBlockOmitted(true)
    #expect(try await Self.device(server) == nil)
    try await control.setDeviceBlockOmitted(false)
    #expect(try await Self.device(server) != nil)
    await server.stop()
    await #expect(throws: MockServerError.stopped) { try await control.setDeviceBlockOmitted(true) }
  }

  @Test("latencyMs answers 204 and delays mutation responses; 0 clears it", .tags(.realTime))
  func latency() async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    #expect(try await Self.control(server, #"{"latencyMs":300}"#).status == 204)
    #expect(server.writeLatency == .milliseconds(300))
    let started = ContinuousClock.now
    #expect(try await Self.ack(server, key: "key-00000001").status == 200)
    #expect(ContinuousClock.now - started >= .milliseconds(300))
    #expect(try await Self.control(server, #"{"latencyMs":0}"#).status == 204)
    #expect(server.writeLatency == .zero)
    // Availability is untouched by a latency-only body.
    #expect(try await Self.device(server)?.denial == nil)
  }

  // MARK: - Invalid bodies

  static let invalidBodies: [String] = [
    #"{"availability":"maybe"}"#,
    #"{"availability":"denied","reason":"nope"}"#,
    #"{"availability":"denied"}"#,
    #"{"latencyMs":60001}"#,
    #"{"latencyMs":-1}"#,
    #"{"availability":"available","latencyMs":"fast"}"#,
    "not json",
    #"{"availability":"available","pad":""# + String(repeating: "x", count: 1024) + #""}"#,
  ]

  @Test("An invalid body answers 400 invalid-control and changes nothing", arguments: invalidBodies)
  func invalid(body: String) async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    let response = try await Self.control(server, body)
    #expect(response.status == 400)
    let object = try #require(try JSONSerialization.jsonObject(with: response.body) as? [String: String])
    #expect(object == ["error": "invalid-control"])
    #expect(server.writeMode == .available)
    #expect(server.writeLatency == .zero)
  }

  @Test("A body over 1024 bytes is refused even when otherwise valid")
  func oversized() {
    let valid = #"{"availability":"available"}"#
    #expect(MockControlRouter.plan(Data(valid.utf8)) != nil)
    let padded = Data((valid + String(repeating: " ", count: 1025 - valid.utf8.count)).utf8)
    #expect(padded.count == 1025)
    #expect(MockControlRouter.plan(padded) == nil)
  }

  // MARK: - Routing and recording

  @Test("With controlRoutes off every /__mock/* path answers 404 like an unknown route")
  func disabled() async throws {
    let server = try await Self.start(controlRoutes: false)
    defer { Task { await server.stop() } }
    let unknown = try await Self.call(server, "GET", "/api/nope")
    for (method, path) in [("POST", "/__mock/writes"), ("GET", "/__mock/writes"), ("POST", "/__mock/other")] {
      let response = try await Self.call(
        server, method, path, headers: ["Content-Type: application/json"],
        body: method == "POST" ? #"{"availability":"omit-device"}"# : nil)
      #expect(response.status == 404)
      #expect(response.body == unknown.body)
    }
    #expect(try await Self.device(server) != nil, "nothing was applied")
  }

  @Test("With controlRoutes on, another /__mock/ path is 404 and GET /__mock/writes is 405")
  func otherPaths() async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    #expect(try await Self.call(server, "POST", "/__mock/other", body: "{}").status == 404)
    let get = try await Self.call(server, "GET", "/__mock/writes")
    #expect(get.status == 405)
    #expect(get.header("Allow") == "POST")
  }

  @Test("Control requests are recorded with operation nil")
  func recorded() async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    _ = try await Self.control(server, #"{"availability":"available"}"#)
    _ = try await Self.control(server, #"{"availability":"maybe"}"#)
    let control = try await server.recordedRequests().filter { $0.target == "/__mock/writes" }
    #expect(control.map(\.status) == [204, 400])
    #expect(control.allSatisfy { $0.operation == nil && $0.method == "POST" })
  }

  @Test("setWrites clears a denial set by the control route")
  func setterClearsControlDenial() async throws {
    let server = try await Self.start()
    defer { Task { await server.stop() } }
    _ = try await Self.control(server, #"{"availability":"denied","reason":"auth-mode-none"}"#)
    #expect(try await Self.device(server)?.denial == .known(.authModeNone))
    try await server.setWrites(.available)
    #expect(try await Self.device(server)?.denial == nil)
  }
}
