import Testing
@testable import PulseKit
import PulseMock

@Suite("Contract fixture index", .tags(.fixtures))
struct FixtureIndexTests {
  @Test("Fixture matches its index expectation", arguments: try FixtureCatalog.entries())
  func entryMatchesIndex(_ entry: FixtureEntry) throws {
    let catalog = try FixtureCatalog.locate()
    let disposition = try FixtureDecoderRegistry.check(entry, in: catalog)
    if disposition == .deferred {
      // Deferred is visible, never silent: the case passes only for an operation listed in deferredOperations.
      #expect(FixtureDecoderRegistry.deferredOperations.contains(entry.operation))
    }
  }
}

@Suite("Contract fixture index coverage", .tags(.fixtures))
struct FixtureIndexCoverageTests {
  @Test("Every connect-link and handshake fixture is verified, not deferred", arguments: [FixtureKind.connectLink, .handshake])
  func linkAndHandshakeAreVerified(_ kind: FixtureKind) throws {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries().filter { $0.kind == .known(kind) }
    #expect(!entries.isEmpty)
    for entry in entries { #expect(try FixtureDecoderRegistry.check(entry, in: catalog) == .verified, "\(entry)") }
  }

  @Test("Every entry has a ContractOperation case or is a known non-HTTP key")
  func everyEntryIsModelled() throws {
    let catalog = try FixtureCatalog.locate()
    for entry in try catalog.entries() {
      #expect(entry.contractOperation != nil || PushFixtureCheck.nonHTTPOperations.contains(entry.operation),
              "\(entry) has an operation with no ContractOperation case")
    }
  }

  @Test("Every push fixture is verified, not deferred", arguments: [
    "push-pairing", "push-device", "push-payload", "push-follow", "push-unfollow", "push-live-activity",
  ])
  func pushIsVerified(_ group: String) throws {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries().filter { $0.group == group }
    #expect(!entries.isEmpty)
    for entry in entries { #expect(try FixtureDecoderRegistry.check(entry, in: catalog) == .verified, "\(entry)") }
  }

  @Test("Every mutation and parity fixture is verified, not deferred", arguments: [
    "mutations-ack", "mutations-ack-remove", "mutations-silence", "mutations-silence-expire", "scope",
  ])
  func mutationsAreVerified(_ group: String) throws {
    let catalog = try FixtureCatalog.locate()
    let entries = try catalog.entries().filter { $0.group == group }
    #expect(!entries.isEmpty)
    for entry in entries { #expect(try FixtureDecoderRegistry.check(entry, in: catalog) == .verified, "\(entry)") }
  }
}
