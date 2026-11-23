import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("PartState")
struct PartStateTests {
  static let goodText = "2026-08-22T19:03:22Z"
  static let good = Date(timeIntervalSince1970: 1_787_425_402)

  static func availability(_ state: String, lastGoodAt: String? = goodText, message: String? = "busy") -> DataAvailability {
    DataAvailability(lastGoodAt: lastGoodAt, message: message, source: .known(.renderedEstate),
                     state: OpenEnum(rawValue: state))
  }

  @Test("Each availability state") func eachState() {
    #expect(PartState(Self.availability("current")) == .current)
    #expect(PartState(Self.availability("stale")) == .stale(lastGoodAt: Self.good, message: "busy"))
    #expect(PartState(Self.availability("unavailable")) == .unavailable(lastGoodAt: Self.good, message: "busy"))
    #expect(PartState(Self.availability("not-configured")) == .notConfigured)
  }

  @Test("An unknown state is unavailable") func unknownState() {
    let part = PartState(Self.availability("lost"))
    #expect(part == .unavailable(lastGoodAt: Self.good, message: "busy"))
    #expect(!part.isCurrent)
  }

  @Test("An unparseable lastGoodAt is nil") func unparseable() {
    let part = PartState(Self.availability("stale", lastGoodAt: "yesterday"))
    #expect(part == .stale(lastGoodAt: nil, message: "busy"))
    #expect(part.lastGoodAt == nil)
  }

  @Test("Legacy source health") func compat() {
    #expect(PartState(compat: SourceHealthCompat(error: nil, lastSuccess: nil, ok: true)) == .current)
    let failed = PartState(compat: SourceHealthCompat(error: "down", lastSuccess: Self.goodText, ok: false))
    #expect(failed == .unavailable(lastGoodAt: Self.good, message: "down"))
    #expect(failed.lastGoodAt == Self.good)
  }

  @Test("isCurrent and lastGoodAt") func accessors() {
    #expect(PartState.current.isCurrent)
    #expect(!PartState.notConfigured.isCurrent)
    #expect(PartState.current.lastGoodAt == nil)
    #expect(PartState.notConfigured.lastGoodAt == nil)
  }
}
