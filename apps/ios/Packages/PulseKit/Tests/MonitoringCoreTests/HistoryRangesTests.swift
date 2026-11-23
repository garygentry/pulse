import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("HistoryRanges offers the index's known ranges in index order")
struct HistoryRangesTests {
  typealias B = TimelineBuilders

  @Test("Unknown and duplicate ranges are dropped, index order kept")
  func targetRanges() {
    let timeline = B.timeline(targets: [B.target("host", "host:web01", ranges: ["24h", "1y", "1h", "24h", "7d"])])
    let offered = HistoryRanges.offered(for: .target(drilldownID: "host:web01", query: .hostCPUUtilization),
                                        timeline: timeline)
    #expect(offered == [.h24, .h1, .d7])
  }

  @Test("No index or no index entry → []")
  func empty() {
    #expect(HistoryRanges.offered(for: .alerts, timeline: nil) == [])
    #expect(HistoryRanges.offered(for: .target(drilldownID: "host:gone", query: .estateLiveness),
                                  timeline: B.timeline()) == [])
    #expect(HistoryRanges.offered(for: .checks(endpoint: "nope"), timeline: B.timeline()) == [])
  }

  @Test("Alerts read alertHistory.ranges; checks read the endpoint target")
  func alertsAndChecks() {
    let timeline = TimelinePayload(
      alertHistory: TimelineAlertHistory(provenance: "vmalert", ranges: [.known(.h6), .unknown("2w"), .known(.h6)]),
      checkHistory: TimelineCheckHistory(endpoints: ["web/http"], provenance: "gatus"), domains: [],
      generatedAt: "2026-01-01T00:00:00Z",
      targets: [B.target("host", "web/http", ranges: ["1h"]), B.target("endpoint", "web/http", ranges: ["6h", "7d"])])
    #expect(HistoryRanges.offered(for: .alerts, timeline: timeline) == [.h6])
    #expect(HistoryRanges.offered(for: .checks(endpoint: "web/http"), timeline: timeline) == [.h6, .d7])
    #expect(HistoryRanges.offered(for: .estate(query: .engineActiveSeries), timeline: timeline) == [])
  }
}
