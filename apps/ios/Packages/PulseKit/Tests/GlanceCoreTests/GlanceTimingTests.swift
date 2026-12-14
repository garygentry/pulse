import Foundation
import Testing
@testable import GlanceCore

@Suite struct GlanceTimingTests {
  @Test func freshnessAndWidgetValues() {
    #expect(GlanceTiming.staleAfter == .seconds(1800))
    #expect(GlanceTiming.widgetReloadAfter == .seconds(900))
    #expect(GlanceTiming.widgetFetchThrottle == .seconds(60))
    #expect(GlanceTiming.widgetFetchTimeout == .seconds(8))
    #expect(GlanceTiming.appReloadCoalesce == .seconds(30))
  }

  @Test func writeValues() {
    #expect(GlanceTiming.writeDeadline == .milliseconds(4500))
    #expect(GlanceTiming.writeMinimumTimeout == .milliseconds(500))
    #expect(GlanceTiming.actionCompletionCap == .seconds(5))
    #expect(GlanceTiming.hintRefreshAfter == .seconds(900))
    // The write deadline leaves room for at least the minimum request timeout inside the 5 s budget.
    #expect(GlanceTiming.writeDeadline + GlanceTiming.writeMinimumTimeout <= GlanceTiming.actionCompletionCap)
  }

  @Test func liveActivityValuesMatchTheServer() {
    // The server's follow stale and dismiss offsets are both 900 s.
    #expect(GlanceTiming.liveActivityStaleAfter == .seconds(900))
    #expect(GlanceTiming.liveActivityDismissAfter == .seconds(900))
  }

  @Test func widgetListLimits() {
    #expect(WidgetListLimits.medium == 3)
    #expect(WidgetListLimits.large == 8)
  }
}
