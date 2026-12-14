import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// The `GET /api/session` device block (contract 1.2) against the fixtures, and 1.0/1.1 compatibility.
@Suite("Session device block", .tags(.fixtures))
struct SessionDeviceTests {
  static func sessionResponses() throws -> [FixtureEntry] {
    try FixtureCatalog.entries().filter { $0.contractOperation == .session && $0.kind == .known(.response) }
  }

  static func decode(_ entry: FixtureEntry) throws -> SessionPayload {
    try JSONDecoder().decode(SessionPayload.self, from: try FixtureCatalog.locate().data(for: entry))
  }

  /// True when the fixture file carries a `device` member.
  static func hasDevice(_ entry: FixtureEntry) throws -> Bool {
    let object = try JSONSerialization.jsonObject(with: try FixtureCatalog.locate().data(for: entry)) as? [String: Any]
    return object?["device"] != nil
  }

  @Test("Every device-* fixture decodes a device block", arguments: try sessionResponses().filter { $0.scenario.hasPrefix("device-") })
  func deviceFixtures(_ entry: FixtureEntry) throws {
    let device = try #require(try Self.decode(entry).device)
    if entry.scenario == "device-writes-available" {
      #expect(device.recognised)
      #expect(device.writes == SessionDevice.Writes(ack: true, silence: true))
      #expect(device.denial == nil)
    } else {
      let raw = String(entry.scenario.dropFirst("device-denied-".count))
      let code = try #require(DeviceWriteDenialCode(rawValue: raw), "\(raw) is not a DeviceWriteDenialCode")
      #expect(device.denial == .known(code))
      #expect(!(device.writes.ack && device.writes.silence))
    }
  }

  @Test("An unknown denial decodes as unknown and resolves to writePathDegraded")
  func unknownDenial() throws {
    let entry = try #require(try Self.sessionResponses().first { $0.scenario == "unknown-enum-device-write-denial" })
    let denial = try #require(try Self.decode(entry).device?.denial)
    #expect(denial.known == nil)
    #expect(denial.resolved == .writePathDegraded)
  }

  @Test("A session without a device member decodes with device nil (1.0/1.1 bodies unchanged)",
        arguments: try sessionResponses().filter { try !hasDevice($0) })
  func absentDevice(_ entry: FixtureEntry) throws {
    let payload = try Self.decode(entry)
    #expect(payload.device == nil)
    // The 1.1 four-argument init still builds the same value.
    #expect(payload == SessionPayload(authMode: payload.authMode, capabilities: payload.capabilities,
                                      contract: payload.contract, identity: payload.identity))
  }

  @Test("Every handshake fixture's session still decodes, with no device block")
  func handshakeSessions() throws {
    let entries = try FixtureCatalog.entries().filter { $0.kind == .known(.handshake) }
    #expect(!entries.isEmpty)
    for entry in entries {
      let file = try JSONDecoder().decode(HandshakeCheck.File.self, from: try FixtureCatalog.locate().data(for: entry))
      #expect(file.session.device == nil, "\(entry)")
    }
  }

  @Test("The writes and live-activity capabilities are named as on the wire")
  func capabilities() throws {
    #expect(KnownCapability.writes == "writes")
    #expect(KnownCapability.liveActivity == "live-activity")
    let entry = try #require(try Self.sessionResponses().first { $0.scenario == "writes-capabilities" })
    let names = try #require(try Self.decode(entry).contract?.capabilities)
    #expect(names.contains(KnownCapability.writes) && names.contains(KnownCapability.liveActivity))
  }

  @Test("A device member of the wrong shape fails the decode at device.…")
  func malformedDevice() {
    let json = #"{"authMode":"none","capabilities":{"ack":false,"proposeEstateEdit":false,"silence":false},"device":{"recognised":"yes"}}"#
    #expect(throws: DecodingError.self) { try JSONDecoder().decode(SessionPayload.self, from: Data(json.utf8)) }
  }

  @Test("The device block round-trips through Codable")
  func roundTrip() throws {
    let device = SessionDevice(recognised: false, id: nil, writes: .init(ack: false, silence: false),
                               denial: .known(.deviceUnrecognised))
    #expect(try JSONDecoder().decode(SessionDevice.self, from: JSONEncoder().encode(device)) == device)
  }
}
