import Foundation
import PulseKit
import Testing
@testable import ConnectionStore

@Suite struct ServerListRecordTests {
  static let golden = #"{"activeID":{"raw":"00000000-0000-4000-8000-000000000001"},"formatVersion":1,"recency":[{"raw":"00000000-0000-4000-8000-000000000001"}],"servers":[{"baseURL":"https://pulse.example.com","id":{"raw":"00000000-0000-4000-8000-000000000001"},"lastHandshake":{"at":1795132800,"capabilities":["push"],"contract":{"major":1,"minor":1},"outcome":"compatible"},"nickname":"pulse.example.com"}]}"#

  static var goldenRecord: ServerListRecord {
    let id = RecordFixtures.id(1)
    let handshake = HandshakeRecord(
      outcome: .known(.compatible), contract: ContractVersion(major: 1, minor: 1), capabilities: ["push"],
      at: Date(timeIntervalSince1970: 1_795_132_800))
    let server = SavedServer(
      id: id, baseURL: URL(string: "https://pulse.example.com")!, nickname: "pulse.example.com",
      lastHandshake: handshake)
    return RecordFixtures.record([server], active: id, recency: [id])
  }

  @Test("encodes to the golden bytes")
  func goldenEncode() throws {
    let data = try Self.goldenRecord.encoded()
    #expect(String(decoding: data, as: UTF8.self) == Self.golden)
  }

  @Test("the golden bytes decode and round-trip")
  func goldenRoundTrip() throws {
    let decoded = try ServerListRecord.decode(Data(Self.golden.utf8)).get()
    #expect(decoded == Self.goldenRecord)
    #expect(String(decoding: try decoded.encoded(), as: UTF8.self) == Self.golden)
  }

  @Test("the empty record round-trips")
  func emptyRoundTrip() throws {
    #expect(try ServerListRecord.decode(ServerListRecord.empty.encoded()).get() == .empty)
    #expect(ServerListRecord.account == "servers.v1")
    #expect(ServerListRecord.currentFormatVersion == 1)
  }

  @Test("garbage bytes are a corrupt record", arguments: [
    "", "not json", "[]", "{}", #"{"formatVersion":1}"#, #"{"formatVersion":"1","servers":[],"recency":[]}"#,
  ])
  func garbage(_ text: String) {
    #expect(ServerListRecord.decode(Data(text.utf8)) == .failure(.corruptRecord))
  }

  @Test("a newer formatVersion is a corrupt record")
  func newerFormat() {
    let text = Self.golden.replacingOccurrences(of: #""formatVersion":1"#, with: #""formatVersion":2"#)
    #expect(ServerListRecord.decode(Data(text.utf8)) == .failure(.corruptRecord))
    #expect(ServerListRecord.peekFormatVersion(Data(text.utf8)) == 2)
    #expect(ServerListRecord.peekFormatVersion(Data("junk".utf8)) == nil)
  }

  @Test("an unknown outcome decodes and resolves to serverUnhealthy")
  func unknownOutcome() throws {
    let text = Self.golden.replacingOccurrences(of: #""outcome":"compatible""#, with: #""outcome":"quantumFlux""#)
    let record = try ServerListRecord.decode(Data(text.utf8)).get()
    let outcome = try #require(record.servers.first?.lastHandshake?.outcome)
    #expect(outcome == .unknown("quantumFlux"))
    #expect(outcome.resolved == .serverUnhealthy)
    #expect(String(decoding: try record.encoded(), as: UTF8.self) == text)
  }

  @Test("serverStarting is a known outcome")
  func serverStartingOutcome() throws {
    let text = Self.golden.replacingOccurrences(of: #""outcome":"compatible""#, with: #""outcome":"serverStarting""#)
    let record = try ServerListRecord.decode(Data(text.utf8)).get()
    #expect(record.servers.first?.lastHandshake?.outcome == .known(.serverStarting))
  }

  @Test("a valid record needs no repair")
  func noRepair() {
    let (record, repairs) = Self.goldenRecord.repaired()
    #expect(repairs.isEmpty)
    #expect(record == Self.goldenRecord)
  }

  @Test("duplicate ids keep the first")
  func duplicateID() {
    let a = RecordFixtures.server(1)
    let dup = SavedServer(id: a.id, baseURL: URL(string: "https://other.example.com")!, nickname: "x", lastHandshake: nil)
    let (record, repairs) = RecordFixtures.record([a, dup], active: a.id, recency: [a.id]).repaired()
    #expect(repairs == [.droppedDuplicateID])
    #expect(record.servers == [a])
    #expect(RecordFixtures.satisfiesInvariants(record))
  }

  @Test("duplicate addresses keep the first")
  func duplicateAddress() {
    let a = RecordFixtures.server(1, host: "pulse.example.com")
    let b = RecordFixtures.server(2, host: "pulse.example.com")
    let (record, repairs) = RecordFixtures.record([a, b], active: a.id, recency: [a.id, b.id]).repaired()
    #expect(repairs == [.droppedDuplicateAddress, .droppedUnknownRecency])
    #expect(record.servers == [a])
    #expect(record.recency == [a.id])
    #expect(RecordFixtures.satisfiesInvariants(record))
  }

  @Test("unknown and duplicate recency entries are dropped")
  func unknownRecency() {
    let a = RecordFixtures.server(1), b = RecordFixtures.server(2)
    let (record, repairs) = RecordFixtures.record(
      [a, b], active: b.id, recency: [b.id, RecordFixtures.id(9), b.id, a.id]
    ).repaired()
    #expect(repairs == [.droppedUnknownRecency])
    #expect(record.recency == [b.id, a.id])
    #expect(RecordFixtures.satisfiesInvariants(record))
  }

  @Test("saved ids missing from recency are appended in display order")
  func missingRecency() {
    let a = RecordFixtures.server(1), b = RecordFixtures.server(2), c = RecordFixtures.server(3)
    let (record, repairs) = RecordFixtures.record([a, b, c], active: b.id, recency: [b.id]).repaired()
    #expect(repairs == [.appendedMissingRecency])
    #expect(record.recency == [b.id, a.id, c.id])
    #expect(RecordFixtures.satisfiesInvariants(record))
  }

  @Test("a dangling active id is cleared, then the most recent is activated")
  func danglingActive() {
    let a = RecordFixtures.server(1), b = RecordFixtures.server(2)
    let (record, repairs) = RecordFixtures.record([a, b], active: RecordFixtures.id(9), recency: [b.id, a.id])
      .repaired()
    #expect(repairs == [.clearedDanglingActive, .activatedMostRecent])
    #expect(record.activeID == b.id)
    #expect(RecordFixtures.satisfiesInvariants(record))
  }

  @Test("a dangling active id on an empty list is cleared")
  func danglingActiveEmpty() {
    let (record, repairs) = RecordFixtures.record([], active: RecordFixtures.id(9), recency: [RecordFixtures.id(9)])
      .repaired()
    #expect(repairs == [.droppedUnknownRecency, .clearedDanglingActive])
    #expect(record == .empty)
  }

  @Test("a missing active id activates the most recent")
  func activateMostRecent() {
    let a = RecordFixtures.server(1), b = RecordFixtures.server(2)
    let (record, repairs) = RecordFixtures.record([a, b], active: nil, recency: [b.id, a.id]).repaired()
    #expect(repairs == [.activatedMostRecent])
    #expect(record.activeID == b.id)
  }

  @Test("repair is idempotent")
  func idempotent() {
    let a = RecordFixtures.server(1), b = RecordFixtures.server(2, host: "pulse1.example.com")
    let messy = RecordFixtures.record([a, a, b], active: RecordFixtures.id(7), recency: [RecordFixtures.id(7)])
    let once = messy.repaired().record
    #expect(RecordFixtures.satisfiesInvariants(once))
    #expect(once.repaired().repairs.isEmpty)
  }

  @Test("id(matching:) compares absoluteString exactly")
  func idMatching() {
    let a = RecordFixtures.server(1, host: "pulse.example.com")
    let record = RecordFixtures.record([a], active: a.id, recency: [a.id])
    #expect(record.id(matching: URL(string: "https://pulse.example.com")!) == a.id)
    #expect(record.id(matching: URL(string: "https://pulse.example.com/")!) == nil)
    #expect(record.id(matching: URL(string: "https://other.example.com")!) == nil)
  }

  @Test("ServerID parses and prints its uuidString")
  func serverIDText() throws {
    let id = try #require(ServerID("00000000-0000-4000-8000-000000000001"))
    #expect(id.description == "00000000-0000-4000-8000-000000000001")
    #expect(ServerID("not-a-uuid") == nil)
    #expect(ServerID.make() != ServerID.make())
  }
}
