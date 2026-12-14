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

/// `MutationRefusalReason(_ error:)`: a `.server` reason through `OpenEnum`, `.internal` when absent, nil otherwise.
@Suite("MutationRefusalReason from PulseError")
struct MutationRefusalReasonInitTests {
  static func server(_ reason: String?) -> PulseError {
    .server(status: 403, code: .known(.invalidRequest), message: "m", retryAfter: nil, reason: reason)
  }

  @Test("A known reason resolves to its case")
  func known() {
    #expect(MutationRefusalReason(Self.server("cross-origin")) == .crossOrigin)
    #expect(MutationRefusalReason(Self.server("upstream-overflow")) == .upstreamOverflow)
  }

  @Test("An unknown reason resolves to internal")
  func unknown() { #expect(MutationRefusalReason(Self.server("future-reason")) == .internal) }

  @Test("A .server with no reason resolves to internal")
  func noReason() { #expect(MutationRefusalReason(Self.server(nil)) == .internal) }

  @Test("A non-server error is nil",
        arguments: [PulseError.timeout, .unreachable(.offline), .nonPulse(.unauthorized(status: 401)), .notReady,
                    .cancelled, .certificateUntrusted])
  func nonServer(_ error: PulseError) { #expect(MutationRefusalReason(error) == nil) }
}
