import Foundation
import PulseKit
import Testing
@testable import PulseMock

@Suite("Session device block", .tags(.fixtures))
struct SessionDeviceMockTests {
  typealias S = MockTestSupport

  // MARK: - Helpers

  /// A placeholder device credential: 43 base64url characters.
  static let credential = String(repeating: "A", count: 43)
  static let device = "X-Pulse-Device: \(credential)"
  static let pushOn = PushSwitches(capability: true, revoked: false)
  static let pushOff = PushSwitches(capability: false, revoked: false)

  /// The `GET /api/session` body the router serves for these switches and headers.
  static func session(
    headers: [String] = [], push: PushSwitches = pushOn, mode: MockWriteMode, condition: MockCondition = .normal
  ) throws -> Data {
    let request = try S.request("/api/session", headers: headers)
    var writes = WriteSwitches(mode: mode)
    let reply = MockRouter.reply(
      to: request, route: MockRouter.match(request), condition: condition, fixtures: try S.fixtures(),
      playback: try S.playback(), ticks: try S.initialTicks(), push: push, writes: &writes)
    guard case .response(let response) = reply else { throw RawHTTPError(description: "session opened a stream") }
    #expect(response.status == 200)
    #expect(writes == WriteSwitches(mode: mode), "a session request changes no write state")
    return response.body
  }

  static func decode(_ body: Data) throws -> SessionPayload { try JSONDecoder().decode(SessionPayload.self, from: body) }

  static func object(_ data: Data) throws -> [String: Any] {
    try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  static func deviceID() throws -> String {
    try #require(try object(S.fixture(.pairingRedeem, .response, "redeemed"))["deviceId"] as? String)
  }

  static func expectDevice(
    _ body: Data, recognised: Bool, writes: Bool, denial: DeviceWriteDenialCode?,
    sourceLocation: SourceLocation = #_sourceLocation
  ) throws {
    let device = try #require(try decode(body).device, sourceLocation: sourceLocation)
    let id = try deviceID()
    #expect(device.recognised == recognised, sourceLocation: sourceLocation)
    #expect(device.id == (recognised ? id : nil), sourceLocation: sourceLocation)
    #expect(device.writes == .init(ack: writes, silence: writes), sourceLocation: sourceLocation)
    #expect(device.denial == denial.map(OpenEnum.known), sourceLocation: sourceLocation)
    // `id` and `denial` are explicit nulls on the wire, as the server sends them.
    let block = try #require(try object(body)["device"] as? [String: Any], sourceLocation: sourceLocation)
    #expect(Set(block.keys) == ["recognised", "id", "writes", "denial"], sourceLocation: sourceLocation)
  }

  // MARK: - Without the header

  static let everyMode: [MockWriteMode] = [
    .unsupported, .available, .denied(.proxy), .denied(.headerDropped), .denied(.refused(.writePathDegraded)),
  ]

  @Test("Push off and no X-Pulse-Device: the typical fixture bytes, whatever the write mode", arguments: everyMode)
  func pushOffWithoutHeaderIsByteIdentical(mode: MockWriteMode) throws {
    let typical = try S.fixture(.session, .response, "typical")
    #expect(try Self.session(push: Self.pushOff, mode: mode) == typical)
  }

  @Test("Push on and no X-Pulse-Device: no device block; everything but contract.capabilities is the fixture's")
  func pushOnWithoutHeader() throws {
    let fixtures = try S.fixtures()
    let unsupported = try Self.session(mode: .unsupported)
    #expect(try Self.decode(unsupported).device == nil)
    #expect(try Self.decode(unsupported).contract?.capabilities == ["live-activity", "push"])
    var expected = try Self.object(fixtures.push.pushCapableSession)
    var contract = try #require(expected["contract"] as? [String: Any])
    contract["capabilities"] = ["live-activity", "push"]
    expected["contract"] = contract
    #expect(NSDictionary(dictionary: try Self.object(unsupported)) == NSDictionary(dictionary: expected))
    // Sorted keys, like the push-capable session.
    #expect(unsupported == (try JSONSerialization.data(
      withJSONObject: expected, options: [.sortedKeys, .withoutEscapingSlashes])))
    #expect(try Self.decode(Self.session(mode: .available)).contract?.capabilities
      == ["live-activity", "push", "writes"])
    #expect(try Self.decode(Self.session(mode: .denied(.proxy))).contract?.capabilities
      == ["live-activity", "push", "writes"])
  }

  @Test("Push off advertises neither writes nor live-activity, even with writes available")
  func pushOffAdvertisesNothing() throws {
    let body = try Self.session(headers: [Self.device], push: Self.pushOff, mode: .available)
    #expect(try Self.decode(body).contract?.capabilities == [])
  }

  @Test("header-dropped: no device block, and the body equals the one served without the header")
  func headerDropped() throws {
    for push in [Self.pushOn, Self.pushOff] {
      let with = try Self.session(headers: [Self.device], push: push, mode: .denied(.headerDropped))
      let without = try Self.session(push: push, mode: .denied(.headerDropped))
      #expect(with == without)
      #expect(try Self.decode(with).device == nil)
    }
  }

  // MARK: - The table

  @Test("A malformed or repeated header, or a revoked device: unrecognised, whatever the mode", arguments: everyMode
    .filter { $0 != .denied(.headerDropped) })
  func unrecognised(mode: MockWriteMode) throws {
    let cases: [([String], PushSwitches)] = [
      (["X-Pulse-Device: \(String(repeating: "A", count: 42))"], Self.pushOn),
      (["X-Pulse-Device: \(String(repeating: "A", count: 42))+"], Self.pushOn),
      (["X-Pulse-Device: Bearer \(Self.credential)"], Self.pushOn),
      ([Self.device, Self.device], Self.pushOn),
      ([Self.device], PushSwitches(capability: true, revoked: true)),
      ([Self.device], PushSwitches(capability: false, revoked: true)),
    ]
    for (headers, push) in cases {
      try Self.expectDevice(
        Self.session(headers: headers, push: push, mode: mode), recognised: false, writes: false,
        denial: .deviceUnrecognised)
    }
  }

  @Test("Push off: unrecognised with push-inactive; the rest of the body is the typical session's")
  func pushInactive() throws {
    let body = try Self.session(headers: [Self.device], push: Self.pushOff, mode: .available)
    try Self.expectDevice(body, recognised: false, writes: false, denial: .pushInactive)
    var object = try Self.object(body)
    object["device"] = nil
    #expect(NSDictionary(dictionary: object)
      == NSDictionary(dictionary: try Self.object(S.fixture(.session, .response, "typical"))))
  }

  static let rows: [(MockWriteMode, Bool, Bool, DeviceWriteDenialCode?)] = [
    (.unsupported, true, false, .capabilityFalse),
    (.available, true, true, nil),
    (.denied(.proxy), true, true, nil),
    (.denied(.refused(.untrustedIdentity)), true, false, .noTrustedIdentity),
    (.denied(.refused(.capabilityFalse)), true, false, .capabilityFalse),
    (.denied(.refused(.writePathDegraded)), true, false, .writePathDegraded),
    (.denied(.refused(.deviceUnauthorized)), false, false, .deviceUnrecognised),
  ]

  @Test("Each write mode gives its device block", arguments: rows.indices)
  func modeRows(index: Int) throws {
    let (mode, recognised, writes, denial) = Self.rows[index]
    try Self.expectDevice(
      Self.session(headers: [Self.device], mode: mode), recognised: recognised, writes: writes, denial: denial)
  }

  static let advertisedRefusals = MutationRefusalReason.allCases.filter {
    ![.untrustedIdentity, .capabilityFalse, .writePathDegraded, .deviceUnauthorized].contains($0)
  }

  @Test("Any other forced refusal advertises writes; the write itself is then refused", arguments: advertisedRefusals)
  func otherRefusalsAdvertiseWrites(reason: MutationRefusalReason) throws {
    try Self.expectDevice(
      Self.session(headers: [Self.device], mode: .denied(.refused(reason))), recognised: true, writes: true,
      denial: nil)
  }

  @Test("The device id is the redeemed fixture's deviceId, read at load")
  func deviceIDFromFixture() throws {
    #expect(try S.fixtures().push.deviceID == Self.deviceID())
  }

  @Test("Any recognised credential is recognised; the issued one is not required")
  func anyWellFormedCredential() throws {
    let issued = try #require(try S.fixtures().push.issuedCredential)
    for credential in [issued, String(repeating: "_", count: 43), String(repeating: "-", count: 43)] {
      try Self.expectDevice(
        Self.session(headers: ["X-Pulse-Device: \(credential)"], mode: .available), recognised: true, writes: true,
        denial: nil)
    }
  }

  @Test("The incompatible conditions keep their own session bodies and add no device block")
  func incompatibleConditions() throws {
    let fixtures = try S.fixtures()
    #expect(try Self.session(headers: [Self.device], mode: .available, condition: .incompatible(.serverTooOld))
      == fixtures.serverTooOldSession)
    #expect(try Self.session(headers: [Self.device], mode: .available, condition: .incompatible(.clientTooOld))
      == fixtures.clientTooOldSession)
  }

  // MARK: - Over the wire

  @Test("A running mock serves the device block and follows setWrites and setPushCapability", .tags(.loopback))
  func loopback() async throws {
    let server = try await MockServer.start(configuration: S.quiet)
    let typical = try S.fixture(.session, .response, "typical")
    #expect(try await S.get(server, "/api/session").body == typical)
    try Self.expectDevice(
      try await S.get(server, "/api/session", headers: [Self.device]).body, recognised: false, writes: false,
      denial: .pushInactive)

    try await server.setPushCapability(true)
    try Self.expectDevice(
      try await S.get(server, "/api/session", headers: [Self.device]).body, recognised: true, writes: false,
      denial: .capabilityFalse)
    try await server.setWrites(.available)
    let available = try await S.get(server, "/api/session", headers: [Self.device])
    #expect(available.header("Cache-Control") == "private, no-store")
    try Self.expectDevice(available.body, recognised: true, writes: true, denial: nil)
    #expect(try Self.decode(available.body).contract?.capabilities == ["live-activity", "push", "writes"])
    try await server.setWriteDenial(.refused(.writePathDegraded))
    try Self.expectDevice(
      try await S.get(server, "/api/session", headers: [Self.device]).body, recognised: true, writes: false,
      denial: .writePathDegraded)
    try await server.setWriteDenial(.headerDropped)
    #expect(try Self.decode(try await S.get(server, "/api/session", headers: [Self.device]).body).device == nil)
    try await server.setDeviceRevoked(true)
    try await server.setWriteDenial(nil)
    try Self.expectDevice(
      try await S.get(server, "/api/session", headers: [Self.device]).body, recognised: false, writes: false,
      denial: .deviceUnrecognised)

    let record = try #require(server.requests.last)
    #expect(record.headers["x-pulse-device"] == "<redacted>")
    #expect(record.deviceHeader.count == 1)
    #expect(record.deviceHeader.scheme == nil)
    #expect(record.deviceHeader.wellFormed)
    await server.stop()
  }
}
