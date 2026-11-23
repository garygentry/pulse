import Foundation
import Testing
@testable import MonitoringCore

@Suite("ContentState")
struct ContentStateTests {
  static func decide(_ hasValue: Bool = true, total: Int, visible: Int, filters: Int = 0,
                     part: PartState = .current) -> ContentState {
    ContentState.decide(hasValue: hasValue, totalCount: total, visibleCount: visible, activeFilterCount: filters,
                        part: part, reason: .noFiringAlerts)
  }

  @Test("No value is loading") func loading() {
    #expect(Self.decide(false, total: 3, visible: 3) == .loading)
    #expect(Self.decide(false, total: 0, visible: 0) == .loading)
  }

  @Test("Visible rows are content") func content() {
    #expect(Self.decide(total: 3, visible: 3) == .content)
    #expect(Self.decide(total: 3, visible: 1, filters: 2) == .content)
  }

  @Test("Filters hiding everything") func filteredEmpty() {
    #expect(Self.decide(total: 3, visible: 0, filters: 2) == .filteredEmpty(activeFilterCount: 2))
  }

  @Test("Nothing to list with a current part") func empty() {
    #expect(Self.decide(total: 0, visible: 0) == .empty(.noFiringAlerts))
  }

  @Test("Nothing to list with a non-current part shows the part marker",
        arguments: [PartState.stale(lastGoodAt: nil, message: nil), .unavailable(lastGoodAt: nil, message: "x"),
                    .notConfigured])
  func nonCurrent(_ part: PartState) {
    #expect(Self.decide(total: 0, visible: 0, part: part) == .content)
  }

  @Test("Rows hidden with no filters (defensive)") func hiddenWithoutFilters() {
    #expect(Self.decide(total: 3, visible: 0, filters: 0) == .content)
  }

  @Test("Negative counts never read empty unless total is zero") func negative() {
    #expect(Self.decide(total: -1, visible: -1) == .content)
    #expect(Self.decide(total: 0, visible: -1) == .empty(.noFiringAlerts))
  }

  @Test("The reason is passed through") func reason() {
    let state = ContentState.decide(hasValue: true, totalCount: 0, visibleCount: 0, activeFilterCount: 0,
                                    part: .current, reason: .noSilences)
    #expect(state == .empty(.noSilences))
    #expect(EmptyReason.allCases.count == 13)
  }
}
