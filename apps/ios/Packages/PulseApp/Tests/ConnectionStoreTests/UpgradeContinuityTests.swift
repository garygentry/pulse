import Foundation
import PulseKit
import Testing
@testable import ConnectionStore

/// A saved list written before the device hint existed loads and re-encodes unchanged.
@Suite struct UpgradeContinuityTests {
  /// A `servers.v1` item as the previous build wrote it: two servers, the second active, both with handshakes.
  static let v1 = #"{"activeID":{"raw":"00000000-0000-4000-8000-000000000002"},"formatVersion":1,"recency":[{"raw":"00000000-0000-4000-8000-000000000002"},{"raw":"00000000-0000-4000-8000-000000000001"}],"servers":[{"baseURL":"https://pulse1.example.com","id":{"raw":"00000000-0000-4000-8000-000000000001"},"lastHandshake":{"at":1795132800,"capabilities":["push"],"contract":{"major":1,"minor":1},"outcome":"compatible"},"nickname":"pulse1.example.com"},{"baseURL":"https://pulse2.example.com","id":{"raw":"00000000-0000-4000-8000-000000000002"},"lastHandshake":{"at":1795132900,"capabilities":[],"outcome":"unreachable"},"nickname":"Second"}]}"#

  static var v1Record: ServerListRecord {
    let first = SavedServer(
      id: RecordFixtures.id(1), baseURL: URL(string: "https://pulse1.example.com")!, nickname: "pulse1.example.com",
      lastHandshake: HandshakeRecord(outcome: .compatible, contract: ContractVersion(major: 1, minor: 1),
                                     capabilities: ["push"], at: Date(timeIntervalSince1970: 1_795_132_800)))
    let second = SavedServer(
      id: RecordFixtures.id(2), baseURL: URL(string: "https://pulse2.example.com")!, nickname: "Second",
      lastHandshake: HandshakeRecord(outcome: .unreachable, contract: nil, capabilities: [],
                                     at: Date(timeIntervalSince1970: 1_795_132_900)))
    return RecordFixtures.record([first, second], active: RecordFixtures.id(2),
                                 recency: [RecordFixtures.id(2), RecordFixtures.id(1)])
  }

  @Test("the v1 fixture loads equal, with no device hint on any record")
  func v1Loads() throws {
    let loaded = try ServerListRecord.decode(Data(Self.v1.utf8)).get()
    #expect(loaded == Self.v1Record)
    #expect(loaded.formatVersion == 1)
    #expect(loaded.activeID == RecordFixtures.id(2))
    #expect(loaded.recency == [RecordFixtures.id(2), RecordFixtures.id(1)])
    #expect(loaded.servers.allSatisfy { $0.lastHandshake != nil && $0.lastHandshake?.device == nil })
  }

  @Test("re-encoding the loaded v1 record gives identical bytes")
  func v1ReencodesByteIdentical() throws {
    let loaded = try ServerListRecord.decode(Data(Self.v1.utf8)).get()
    #expect(String(decoding: try loaded.encoded(), as: UTF8.self) == Self.v1)
  }

  @Test("a record with a device hint decodes, and formatVersion stays 1")
  func recordWithDeviceDecodes() throws {
    var record = Self.v1Record
    record.servers[0].lastHandshake?.device = DeviceWriteHintRecord(
      ack: false, silence: false, denial: "server:push-inactive", at: Date(timeIntervalSince1970: 1_795_132_800))
    let bytes = try record.encoded()
    let text = String(decoding: bytes, as: UTF8.self)
    #expect(text.contains(#""device":{"ack":false,"at":1795132800,"denial":"server:push-inactive","silence":false}"#))
    #expect(text.contains(#""formatVersion":1"#))
    let decoded = try ServerListRecord.decode(bytes).get()
    #expect(decoded == record)
    #expect(decoded.formatVersion == ServerListRecord.currentFormatVersion)
    #expect(ServerListRecord.currentFormatVersion == 1)
  }

  @Test("a nil denial is omitted from the encoded hint")
  func nilDenialOmitted() throws {
    let hint = DeviceWriteHintRecord(ack: true, silence: true, denial: nil, at: Date(timeIntervalSince1970: 0))
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    encoder.dateEncodingStrategy = .secondsSince1970
    #expect(String(decoding: try encoder.encode(hint), as: UTF8.self) == #"{"ack":true,"at":0,"silence":true}"#)
  }
}
