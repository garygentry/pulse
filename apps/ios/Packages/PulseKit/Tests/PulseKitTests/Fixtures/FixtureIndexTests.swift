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
      // Deferred is visible, never silent: the case passes only for the three push keys.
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

  @Test("The only deferred entries belong to push operations")
  func onlyPushIsDeferred() throws {
    let catalog = try FixtureCatalog.locate()
    for entry in try catalog.entries() where !FixtureDecoderRegistry.deferredOperations.contains(entry.operation) {
      #expect(entry.contractOperation != nil, "\(entry) has an operation with no ContractOperation case")
    }
  }
}
