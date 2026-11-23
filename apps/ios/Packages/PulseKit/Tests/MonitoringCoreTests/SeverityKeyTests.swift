import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("SeverityKey")
struct SeverityKeyTests {
  @Test("Known raw values map to themselves") func known() {
    #expect(SeverityKey.normalise("critical") == .critical)
    #expect(SeverityKey.normalise("warning") == .warning)
    #expect(SeverityKey.normalise("info") == .info)
  }

  @Test("Matching is exact and case-sensitive", arguments: ["Critical", " critical ", "", "page", "CRIT", "unknown "])
  func exact(_ raw: String) {
    #expect(SeverityKey.normalise(raw) == .unknown)
  }

  @Test("Overview severity init") func overview() {
    #expect(SeverityKey(OpenEnum<OverviewSeverity>.known(.critical)) == .critical)
    #expect(SeverityKey(OpenEnum<OverviewSeverity>.known(.info)) == .info)
    #expect(SeverityKey(OpenEnum<OverviewSeverity>(rawValue: "page")) == .unknown)
    #expect(SeverityKey(OpenEnum<OverviewSeverity>(rawValue: "Critical")) == .unknown)
  }

  @Test("History severity init") func history() {
    #expect(SeverityKey(OpenEnum<HistorySeverity>.known(.warning)) == .warning)
    #expect(SeverityKey(OpenEnum<HistorySeverity>.known(.unknown)) == .unknown)
    #expect(SeverityKey(OpenEnum<HistorySeverity>(rawValue: "page")) == .unknown)
  }
}
