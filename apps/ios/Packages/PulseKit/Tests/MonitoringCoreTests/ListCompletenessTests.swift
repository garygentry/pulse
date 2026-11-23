import Foundation
import Testing
@testable import MonitoringCore

@Suite("ListCompleteness")
struct ListCompletenessTests {
  @Test("At or above the cap may be incomplete") func cap() {
    #expect(!ListCompleteness.mayBeIncomplete(count: 1023, cap: 1024))
    #expect(ListCompleteness.mayBeIncomplete(count: 1024, cap: 1024))
    #expect(ListCompleteness.mayBeIncomplete(count: 1025, cap: 1024))
  }

  @Test("A non-positive cap never marks") func zero() {
    #expect(!ListCompleteness.mayBeIncomplete(count: 0, cap: 0))
    #expect(!ListCompleteness.mayBeIncomplete(count: 5, cap: 0))
  }

  @Test("Contract limits used by the lists") func limits() {
    #expect(ListCompleteness.mayBeIncomplete(count: ContractLimits.alerts, cap: ContractLimits.alerts))
    #expect(ContractLimits.declaredVersusScraped == 4096)
    #expect(ContractLimits.checkEndpoints == 511)
  }
}
