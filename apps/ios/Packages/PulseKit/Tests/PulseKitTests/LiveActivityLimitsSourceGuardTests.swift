import Foundation
import Testing
@testable import PulseKit
import PulseMock
import PulseTestSupport

/// Pins `LiveActivityLimits` to `CONTRACT_LIMITS.liveActivity` in the web-data limits module, the generated limits
/// table in `CONTRACT.md`, and the push contract's `APNS_TOKEN_PATTERN`. Rows and keys are found by key, never by line.
@Suite("LiveActivityLimits matches the contract sources", .tags(.sourceScan, .fixtures))
struct LiveActivityLimitsSourceGuardTests {
  typealias Guard = MutationLimitsSourceGuardTests

  static let group = "Live Activity follows"
  static let swiftPath = "Packages/PulseKit/Sources/PulseKit/LiveActivity/AlertActivityState.swift"

  static let intKeys: [(String, Int)] = [
    ("payloadBytes", LiveActivityLimits.payloadBytes),
    ("maxFollowsPerDevice", LiveActivityLimits.maxFollowsPerDevice),
    ("tokenMinChars", LiveActivityLimits.tokenMinChars),
    ("tokenMaxChars", LiveActivityLimits.tokenMaxChars),
  ]

  @Test("Every CONTRACT_LIMITS.liveActivity key is mirrored")
  func coverage() throws {
    let ts = Guard.tsGroup("liveActivity", in: try Guard.sources(swift: Self.swiftPath).limitsTS)
    try #require(!ts.isEmpty)
    #expect(Set(ts.keys) == Set(Self.intKeys.map(\.0)).union(["maxLifetimeSeconds"]))
  }

  @Test("Integer constants equal limits.ts and the CONTRACT.md table")
  func integers() throws {
    let s = try Guard.sources(swift: Self.swiftPath)
    let ts = Guard.tsGroup("liveActivity", in: s.limitsTS)
    let rows = Guard.tableRows(s.contractMD)
    for (key, swift) in Self.intKeys {
      let tsValue = try #require(ts[key]?.int, "\(key)")
      #expect(swift == tsValue, "\(key)")
      #expect(try Guard.row(Self.group, key, in: rows) == .int(swift), "\(key)")
    }
  }

  @Test("maxLifetime equals maxLifetimeSeconds")
  func lifetime() throws {
    let s = try Guard.sources(swift: Self.swiftPath)
    let seconds = try #require(Guard.tsGroup("liveActivity", in: s.limitsTS)["maxLifetimeSeconds"]?.int)
    #expect(LiveActivityLimits.maxLifetime == .seconds(seconds))
    #expect(try Guard.row(Self.group, "maxLifetimeSeconds", in: Guard.tableRows(s.contractMD)) == .int(seconds))
  }

  @Test("The activity-token regex bounds equal tokenMinChars/tokenMaxChars and APNS_TOKEN_PATTERN")
  func tokenRegex() throws {
    let s = try Guard.sources(swift: Self.swiftPath)
    let ts = Guard.tsGroup("liveActivity", in: s.limitsTS)
    let min = try #require(ts["tokenMinChars"]?.int)
    let max = try #require(ts["tokenMaxChars"]?.int)
    let swift = try #require(PushLimitsSourceGuardTests.swiftPattern("activityTokenRegex", in: s.swift))
    #expect(swift == "^[0-9a-f]{\(min),\(max)}$")
    let contractDir = try FixtureCatalog.locate().resolvedRoot
    let pushTS = try String(
      contentsOf: contractDir.deletingLastPathComponent().appending(path: "packages/web-data/src/contract/push.ts"),
      encoding: .utf8)
    let apns = try #require(PushLimitsSourceGuardTests.tsPattern("APNS_TOKEN_PATTERN", in: pushTS))
    #expect(apns.body == swift)
  }

  @Test("isActivityToken accepts lowercase hex in bounds only")
  func predicate() {
    let min = LiveActivityLimits.tokenMinChars, max = LiveActivityLimits.tokenMaxChars
    #expect(LiveActivityLimits.isActivityToken(String(repeating: "a", count: min)))
    #expect(LiveActivityLimits.isActivityToken(String(repeating: "0", count: max)))
    #expect(!LiveActivityLimits.isActivityToken(String(repeating: "a", count: min - 1)))
    #expect(!LiveActivityLimits.isActivityToken(String(repeating: "a", count: max + 1)))
    #expect(!LiveActivityLimits.isActivityToken(String(repeating: "A", count: min)))
    #expect(!LiveActivityLimits.isActivityToken(String(repeating: "g", count: min)))
  }
}
