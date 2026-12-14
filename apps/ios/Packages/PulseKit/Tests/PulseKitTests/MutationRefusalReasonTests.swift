import Foundation
import Testing
@testable import PulseKit
import PulseMock

/// Pins `MutationRefusalReason` raw values to `MUTATION_REASONS` in the web-data mutation wire file, in order.
@Suite("MutationRefusalReason matches MUTATION_REASONS", .tags(.sourceScan, .fixtures))
struct MutationRefusalReasonTests {
  @Test("Raw values equal MUTATION_REASONS in order")
  func rawValues() throws {
    let repo = try FixtureCatalog.locate().resolvedRoot.deletingLastPathComponent()
    let text = try String(contentsOf: repo.appending(path: "packages/web-data/src/wire/mutations.ts"), encoding: .utf8)
    let list = KnownCapabilityTests.frozenList("MUTATION_REASONS", in: text)
    try #require(list.count == 25)
    #expect(MutationRefusalReason.allCases.map(\.rawValue) == list)
  }

  @Test("The fallback is internal")
  func fallback() {
    #expect(MutationRefusalReason.contractFallback == .internal)
  }
}
