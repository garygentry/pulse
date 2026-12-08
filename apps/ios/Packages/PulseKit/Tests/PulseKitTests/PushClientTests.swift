import Foundation
import Testing
import PulseTestSupport
import PulseMock
@testable import PulseKit

/// The three push calls of `PulseClient` against `StubURLProtocol` hosts (`t-<uuid>.pulse.example.com`).
@Suite("PulseClient push calls", .timeLimit(.minutes(1)))
struct PushClientTests {
  static let token = String(repeating: "A", count: 22)

  static func redeemRequest() throws -> PairingRedeemRequest {
    try PairingRedeemRequest(validatingToken: token, displayName: "Example iPhone")
  }

  static func registrationRequest() throws -> DeviceRegistrationRequest {
    try DeviceRegistrationRequest(apnsToken: Data(count: 32), environment: .production, preferences: .defaults)
  }

  static func json(_ data: Data?) throws -> NSDictionary {
    let data = try #require(data)
    return try #require(try JSONSerialization.jsonObject(with: data) as? NSDictionary)
  }

  static func redeemed() throws -> Data { try ContractFixtures.data("fixtures/push-pairing/redeemed.json") }
  static func registered() throws -> Data { try ContractFixtures.data("fixtures/push-device/registered.json") }

  /// Number of header keys equal to `name`, case-insensitively.
  static func headerCount(_ request: RecordedRequest, _ name: String) -> Int {
    request.headers.keys.filter { $0.caseInsensitiveCompare(name) == .orderedSame }.count
  }

  // MARK: Redeem

  @Test("redeem request shape")
  func redeemRequestShape() async throws {
    let stub = StubClient([.json(201, try Self.redeemed())])
    _ = try await stub.client.redeemPairing(try Self.redeemRequest())
    #expect(stub.host.requests.count == 1)
    let r = try #require(stub.host.requests.first)
    #expect(r.method == "POST")
    #expect(r.url.path == "/api/push/pairings/redeem")
    #expect(try Self.json(r.body) == ["displayName": "Example iPhone", "token": Self.token] as NSDictionary)
    #expect(r.header("Content-Type") == "application/json")
    #expect(r.header("Accept") == "application/json")
    #expect(r.header("Authorization") == nil)
    #expect(r.header("If-None-Match") == nil)
    #expect(r.timeoutInterval == 10)
  }

  @Test("redeem result")
  func redeemResult() async throws {
    let stub = StubClient([.json(201, try Self.redeemed())])
    let redemption = try await stub.client.redeemPairing(try Self.redeemRequest())
    let fixture = try Self.json(try Self.redeemed())
    #expect(redemption.credential.revealForAuthorization() == fixture["credential"] as? String)
    #expect(redemption.deviceID.rawValue == "dev_AAAAAAAAAAI")
  }

  @Test("redeem bad credential throws a field-free pattern mismatch")
  func redeemBadCredential() async throws {
    let body = try ClientTestSupport.serialise([
      "credential": String(repeating: "A", count: 42), "deviceId": "dev_AAAAAAAAAAI",
    ])
    let stub = StubClient([.json(201, body)])
    let expected = PulseError.decoding(DecodingDiagnostics(operation: .pairingRedeem, codingPath: "",
                                                           kind: "patternMismatch"))
    await #expect(throws: expected) { try await stub.client.redeemPairing(try Self.redeemRequest()) }
  }

  @Test("redeem bad device id throws .decoding")
  func redeemBadDeviceID() async throws {
    let body = try ClientTestSupport.serialise([
      "credential": String(repeating: "A", count: 43), "deviceId": "device-1",
    ])
    let stub = StubClient([.json(201, body)])
    do {
      _ = try await stub.client.redeemPairing(try Self.redeemRequest())
      Issue.record("expected .decoding")
    } catch let error as PulseError {
      guard case .decoding(let d) = error else { Issue.record("expected .decoding, got \(error)"); return }
      #expect(d.kind == "patternMismatch")
      #expect(d.codingPath == "")
    }
  }

  static func errorEntries(group: String) throws -> [FixtureEntry] {
    try ContractFixtures.entries().filter { $0.group == group && $0.kind.known == .error }
  }

  @Test("redeem refusals: every push-pairing error fixture at its status")
  func redeemRefusals() async throws {
    let entries = try Self.errorEntries(group: "push-pairing")
    #expect(!entries.isEmpty)
    for entry in entries {
      let data = try FixtureCatalog.locate().data(for: entry)
      let envelope = try JSONDecoder().decode(ErrorEnvelope.self, from: data)
      let status = try #require(entry.status)
      let stub = StubClient([.json(status, data)])
      let expected = PulseError.server(status: status, code: envelope.code, message: envelope.message,
                                       retryAfter: nil)
      await #expect(throws: expected, "\(entry.description)") {
        try await stub.client.redeemPairing(try Self.redeemRequest())
      }
    }
  }

  // MARK: PUT

  @Test("put request shape")
  func putRequestShape() async throws {
    let stub = StubClient([.json(200, try Self.registered())])
    _ = try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    let r = try #require(stub.host.requests.first)
    #expect(r.method == "PUT")
    #expect(r.url.path == "/api/push/device")
    let authorization = try #require(r.header("Authorization"))
    #expect(authorization.wholeMatch(of: #/^Bearer [A-Za-z0-9_-]{43}$/#) != nil)
    #expect(authorization == "Bearer " + TestCredential.a.revealForAuthorization())
    #expect(Self.headerCount(r, "Authorization") == 1)
    let expected: NSDictionary = [
      "apnsToken": String(repeating: "0", count: 64),
      "environment": "production",
      "preferences": ["critical": true, "info": true, "warning": true],
    ]
    #expect(try Self.json(r.body) == expected)
    #expect(r.header("Content-Type") == "application/json")
    #expect(r.timeoutInterval == 10)
  }

  @Test("put decoded, including an unknown environment")
  func putDecoded() async throws {
    let stub = StubClient([.json(200, try Self.registered())])
    let response = try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    let fixture = try JSONDecoder().decode(DeviceRegistrationResponse.self, from: try Self.registered())
    #expect(response.deviceId == fixture.deviceId)
    #expect(response.environment == fixture.environment)
    #expect(response.preferences == fixture.preferences)
    #expect(response.seenAt == fixture.seenAt)

    var object = try ClientTestSupport.object("fixtures/push-device/registered.json")
    object["environment"] = "future-value"
    let future = StubClient([.json(200, try ClientTestSupport.serialise(object))])
    let variant = try await future.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    #expect(variant.environment == .unknown("future-value"))
  }

  @Test("put 401 envelope is .server(401, UNAUTHORIZED)")
  func put401Envelope() async throws {
    let data = try ContractFixtures.data("fixtures/push-device/unauthorized.json")
    let envelope = try JSONDecoder().decode(ErrorEnvelope.self, from: data)
    let stub = StubClient([.json(401, data)])
    await #expect(throws: PulseError.server(status: 401, code: .known(.unauthorized), message: envelope.message,
                                            retryAfter: nil)) {
      try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    }
  }

  @Test("put 401 HTML is .nonPulse(.unauthorized)")
  func put401HTML() async throws {
    let stub = StubClient([.respond(status: 401, headers: ["Content-Type": "text/html"],
                                    body: Data("<html></html>".utf8))])
    await #expect(throws: PulseError.nonPulse(.unauthorized(status: 401))) {
      try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    }
  }

  @Test("no cache: a second PUT sends no If-None-Match")
  func noCache() async throws {
    let step = StubURLProtocol.Step.json(200, try Self.registered(), headers: ["ETag": "\"x\""])
    let stub = StubClient([step, step])
    _ = try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    _ = try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    #expect(stub.host.requests.count == 2)
    #expect(stub.host.requests.allSatisfy { $0.header("If-None-Match") == nil })
  }

  // MARK: DELETE

  @Test("delete 204 without Content-Type succeeds")
  func delete204NoContentType() async throws {
    let stub = StubClient([.respond(status: 204)])
    try await stub.client.deleteDevice(credential: TestCredential.b)
    let r = try #require(stub.host.requests.first)
    #expect(r.method == "DELETE")
    #expect(r.url.path == "/api/push/device")
    #expect(r.body == nil || r.body?.isEmpty == true)
    #expect(r.header("Content-Type") == nil)
    #expect(Self.headerCount(r, "Authorization") == 1)
    #expect(r.header("Authorization") == "Bearer " + TestCredential.b.revealForAuthorization())
  }

  @Test("delete 204 with Content-Type succeeds")
  func delete204WithContentType() async throws {
    let stub = StubClient([.respond(status: 204, headers: ["Content-Type": "application/json"])])
    try await stub.client.deleteDevice(credential: TestCredential.a)
  }

  @Test("delete 200 is refused")
  func delete200Refused() async throws {
    let stub = StubClient([.json(200, Data("{}".utf8))])
    await #expect(throws: PulseError.nonPulse(.notJSON(contentType: "application/json"))) {
      try await stub.client.deleteDevice(credential: TestCredential.a)
    }
  }

  // MARK: Transport

  @Test("no retry: one request, the second step left unconsumed")
  func noRetry() async throws {
    let stub = StubClient([.fail(.networkConnectionLost), .json(201, try Self.redeemed())])
    await #expect(throws: PulseError.unreachable(.lost)) {
      try await stub.client.redeemPairing(try Self.redeemRequest())
    }
    #expect(stub.host.requests.count == 1)
    #expect(stub.host.unscriptedRequestCount == 0)
  }

  @Test("timeout is .timeout for each call, distinct from .unreachable")
  func timeoutDistinct() async throws {
    let stub = StubClient([.fail(.timedOut), .fail(.timedOut), .fail(.timedOut)])
    await #expect(throws: PulseError.timeout) { try await stub.client.redeemPairing(try Self.redeemRequest()) }
    await #expect(throws: PulseError.timeout) {
      try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    }
    await #expect(throws: PulseError.timeout) { try await stub.client.deleteDevice(credential: TestCredential.a) }
  }

  @Test("a refused connection is .unreachable(.refused)")
  func unreachableDistinct() async throws {
    let stub = StubClient([.fail(.cannotConnectToHost), .fail(.cannotConnectToHost), .fail(.cannotConnectToHost)])
    await #expect(throws: PulseError.unreachable(.refused)) {
      try await stub.client.redeemPairing(try Self.redeemRequest())
    }
    await #expect(throws: PulseError.unreachable(.refused)) {
      try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    }
    await #expect(throws: PulseError.unreachable(.refused)) {
      try await stub.client.deleteDevice(credential: TestCredential.a)
    }
  }

  @Test("a redirect is refused and never followed")
  func redirectRefused() async throws {
    let location = "https://other.pulse.example.com/api/push/device"
    let stub = StubClient([.respond(status: 307, headers: ["Location": location])])
    await #expect(throws: PulseError.nonPulse(.redirect(status: 307))) {
      try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    }
    #expect(stub.host.requests.count == 1)
    #expect(stub.host.requests.first?.url.host() == stub.host.name)
  }

  @Test("https only: an http base never reaches the network")
  func httpsOnly() async throws {
    let stub = StubClient([.json(201, try Self.redeemed())], scheme: "http")
    await #expect(throws: PulseError.unreachable(.noRoute)) {
      try await stub.client.redeemPairing(try Self.redeemRequest())
    }
    await #expect(throws: PulseError.unreachable(.noRoute)) {
      try await stub.client.putDevice(try Self.registrationRequest(), credential: TestCredential.a)
    }
    await #expect(throws: PulseError.unreachable(.noRoute)) {
      try await stub.client.deleteDevice(credential: TestCredential.a)
    }
    #expect(stub.host.requests.isEmpty)
  }

  @Test("cancellation surfaces .cancelled and stops the load")
  func cancelled() async throws {
    let stub = StubClient([.hang])
    let client = stub.client
    let task = Task { () async -> PulseError? in
      do throws(PulseError) {
        try await client.deleteDevice(credential: TestCredential.a)
        return nil
      } catch {
        return error
      }
    }
    #expect(await eventually { stub.host.requests.count == 1 })
    task.cancel()
    let outcome = await task.value
    #expect(outcome == .cancelled)
    #expect(await eventually { stub.host.stopLoadingCount == 1 })
  }

  @Test("an over-limit body throws the synthesised 413 without sending")
  func overLimitBodyNotSent() async throws {
    let stub = StubClient([.json(201, try Self.redeemed())])
    let endpoint = Endpoint.pairingRedeem(body: Data(count: PushLimits.requestBodyBytes + 1))
    let client = stub.client
    await #expect(throws: PulseError.server(status: 413, code: .known(.payloadTooLarge), message: "",
                                            retryAfter: nil)) {
      try await PulseClient.$oversizedBodyHook.withValue({}) {
        _ = try await client.perform(endpoint, as: PairingRedeemResponse.self)
      }
    }
    #expect(stub.host.requests.isEmpty)
    #expect(stub.host.unscriptedRequestCount == 0)
  }

  @Test("a body exactly at the limit is sent")
  func atLimitBodySent() async throws {
    let stub = StubClient([.json(201, try Self.redeemed())])
    let endpoint = Endpoint.pairingRedeem(body: Data(count: PushLimits.requestBodyBytes))
    _ = try await stub.client.perform(endpoint, as: PairingRedeemResponse.self)
    #expect(stub.host.requests.first?.body?.count == PushLimits.requestBodyBytes)
  }
}
