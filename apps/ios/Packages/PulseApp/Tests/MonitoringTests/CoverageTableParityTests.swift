import AppShell
import Foundation
@testable import MonitoringCore
import PulseKit
import Testing

/// MonitoringCore keeps its own copies of the web's coverage and declared-versus-scraped status tables (it cannot
/// import AppShell). This suite checks each copy against `StatusTables`, key by key.
@Suite("MonitoringCore coverage tables equal StatusTables")
struct CoverageTableParityTests {
  @Test func coverageKeysMatch() {
    #expect(Set(CoverageClassification.allCases.map(\.rawValue)) == Set(HostCoverageKey.allCases.map(\.rawValue)))
    #expect(Set(CoreIndirections.coverage.keys) == Set(HostCoverageKey.allCases.map(\.rawValue)))
  }

  @Test(arguments: CoverageClassification.allCases)
  func coverageBaseStatus(_ classification: CoverageClassification) throws {
    let key = try #require(HostCoverageKey(rawValue: classification.rawValue))
    #expect(classification.baseStatus == StatusTables.coverage(key))
  }

  @Test func declaredScrapeKeysMatch() {
    #expect(Set(DiffOutcome.allCases.map(\.rawValue)) == Set(DeclaredScrapeState.allCases.map(\.rawValue)))
    #expect(Set(CoreIndirections.declaredScrape.keys) == Set(DeclaredScrapeState.allCases.map(\.rawValue)))
  }

  @Test(arguments: DiffOutcome.allCases)
  func declaredScrapeStatus(_ outcome: DiffOutcome) throws {
    let state = try #require(DeclaredScrapeState(rawValue: outcome.rawValue))
    let core = try #require(CoreIndirections.declaredScrape[outcome.rawValue])
    #expect(core == StatusTables.declaredScrape(.known(state)))
  }

  @Test func unknownDeclaredScrapeIsUnknown() {
    #expect(StatusTables.declaredScrape(.unknown("future-value")) == .unknown)
    #expect(CoreIndirections.declaredScrape["unknown"] == .unknown)
  }
}
