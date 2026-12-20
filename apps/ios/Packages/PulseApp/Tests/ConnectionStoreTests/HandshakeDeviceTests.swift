import Foundation
import PulseKit
import Testing
@testable import ConnectionStore

/// How a handshake result becomes `HandshakeRecord.device`.
@MainActor
@Suite("Handshake device hint", .timeLimit(.minutes(1)))
struct HandshakeDeviceTests {
  private let at = Date(timeIntervalSince1970: 1_795_132_800)

  private func session(capabilities: [String], device: SessionDevice? = nil) -> SessionPayload {
    FakeConnection.session(major: 1, minor: 2, capabilities: capabilities, device: device)
  }

  private func block(ack: Bool, silence: Bool, denial: DeviceWriteDenialCode?) -> SessionDevice {
    SessionDevice(recognised: true, id: "dev_AAAAAAAAAAA", writes: .init(ack: ack, silence: silence),
                  denial: denial.map { .known($0) })
  }

  @Test("a device block becomes the record's hint")
  func deviceBlockToRecord() throws {
    let denied = block(ack: false, silence: false, denial: .pushInactive)
    let record = try #require(HandshakeRecord(
      session: .success(session(capabilities: ["push"], device: denied)), sentCredential: true, at: at))
    #expect(record.device == DeviceWriteHintRecord(ack: false, silence: false, denial: "server:push-inactive", at: at))

    let open = block(ack: true, silence: true, denial: nil)
    let available = try #require(HandshakeRecord(
      session: .success(session(capabilities: ["push", "writes"], device: open)), sentCredential: true, at: at))
    #expect(available.device == DeviceWriteHintRecord(ack: true, silence: true, denial: nil, at: at))
  }

  @Test("an unknown denial code is kept as its server string")
  func unknownDenialKept() {
    let device = SessionDevice(recognised: true, id: nil, writes: .init(ack: false, silence: false),
                               denial: .unknown("future-denial"))
    #expect(DeviceWriteHintRecord(device, at: at).denial == "server:future-denial")
  }

  @Test("a block with a false write and no denial gets server:capability-false")
  func malformedBlockKeepsInvariant() {
    let record = DeviceWriteHintRecord(block(ack: true, silence: false, denial: nil), at: at)
    #expect(record == DeviceWriteHintRecord(ack: true, silence: false, denial: "server:capability-false", at: at))
  }

  @Test("header sent, no block, writes advertised → credential-not-received")
  func credentialNotReceived() throws {
    let record = try #require(HandshakeRecord(
      session: .success(session(capabilities: ["push", "writes"])), sentCredential: true, at: at))
    #expect(record.device == DeviceWriteHintRecord(ack: false, silence: false, denial: "credential-not-received", at: at))
    #expect(record.outcome == .known(.compatible))
  }

  @Test("header sent, no block, no writes capability → unsupported")
  func unsupported() throws {
    let record = try #require(HandshakeRecord(
      session: .success(session(capabilities: ["push"])), sentCredential: true, at: at))
    #expect(record.device == DeviceWriteHintRecord(ack: false, silence: false, denial: "unsupported", at: at))
  }

  @Test("no header sent → no hint from this handshake")
  func notSentIsNil() throws {
    let record = try #require(HandshakeRecord(
      session: .success(session(capabilities: ["push", "writes"])), at: at))
    #expect(record.device == nil)
  }

  @Test("a failure has no hint and keeps its outcome", arguments: [true, false])
  func failureIsNil(sent: Bool) throws {
    let record = try #require(HandshakeRecord(session: .failure(.timeout), sentCredential: sent, at: at))
    #expect(record.device == nil)
    #expect(record.outcome == .known(.unreachable))
  }

  @Test(".cancelled is still no record", arguments: [true, false])
  func cancelledIsNilRecord(sent: Bool) {
    #expect(HandshakeRecord(session: .failure(.cancelled), sentCredential: sent, at: at) == nil)
  }

  @Test("a handshake without a credential carries the previous hint forward")
  func carriedForward() async throws {
    let previous = DeviceWriteHintRecord(ack: false, silence: false, denial: "server:no-trusted-identity",
                                         at: Date(timeIntervalSince1970: 1_700_000_000))
    let earlier = HandshakeRecord(outcome: .compatible, contract: nil, capabilities: ["push"],
                                  at: Date(timeIntervalSince1970: 1_700_000_000))
    var seeded = earlier
    seeded.device = previous
    let id = RecordFixtures.id(1)
    let server = SavedServer(id: id, baseURL: RegistryFixtures.url(1), nickname: "pulse1.example.com",
                             lastHandshake: seeded)
    let h = StoreHarness(record: RecordFixtures.record([server], active: id, recency: [id]))
    await h.launch()
    #expect(await h.waitLive(1))
    #expect(await h.settle { h.store.server(id)?.lastHandshake?.at != earlier.at })
    let updated = try #require(h.store.server(id)?.lastHandshake)
    #expect(updated.device == previous)
    #expect(await h.settle { (try? RegistryFixtures.persisted(h.secure))?.servers.first?.lastHandshake?.at == updated.at })
    let persisted = try #require(try RegistryFixtures.persisted(h.secure))
    #expect(persisted.servers.first?.lastHandshake?.device == previous)
  }

  @Test("a handshake with a credential records the session's block, replacing the old hint")
  func sentRecordsBlock() async throws {
    let provider = StubCredentialProvider()
    let h = StoreHarness(servers: [1], scripts: [1: .init(
      handshake: .compatible(capabilities: ["push", "writes"]),
      device: block(ack: true, silence: true, denial: nil))])
    h.store.setHandshakeCredentialProvider(provider)
    await h.launch()
    #expect(await h.waitLive(1))
    let id = try #require(h.id(1))
    #expect(await h.settle { h.store.server(id)?.lastHandshake?.device != nil })
    let device = try #require(h.store.server(id)?.lastHandshake?.device)
    #expect(device.ack && device.silence && device.denial == nil)
  }
}

/// A provider that hands out the placeholder credential and records every request.
@MainActor
final class StubCredentialProvider: HandshakeCredentialProvider {
  static let raw = String(repeating: "A", count: 43)
  private(set) var requests: [ServerID] = []
  /// Only these servers get a credential; nil means every server.
  var only: Set<ServerID>?

  func credential(for server: ServerID) -> DeviceCredential? {
    requests.append(server)
    if let only, !only.contains(server) { return nil }
    return DeviceCredential(validating: Self.raw)
  }
}
