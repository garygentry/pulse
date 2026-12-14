import Foundation
import MonitoringCore
import PulseKit
import PulseMock
import Testing
@testable import GlanceCore

@Suite struct WidgetAlertListTests {
  typealias P = PresentationBuilders

  /// Every accepted `GET /api/overview` response fixture, found through the catalog (no hard-coded list).
  static func overviewFixtures() throws -> [(String, OverviewSnapshotV2)] {
    let catalog = try FixtureCatalog.locate()
    return try catalog.entries()
      .filter { $0.contractOperation == .overview && $0.kind == .known(.response) && $0.expect == .accept }
      .map { ($0.scenario, try JSONDecoder().decode(OverviewSnapshotV2.self, from: catalog.data(for: $0))) }
  }

  @Test func orderIsServerOrderForEveryOverviewFixture() throws {
    let fixtures = try Self.overviewFixtures()
    #expect(!fixtures.isEmpty)
    for (scenario, overview) in fixtures {
      let total = overview.alerts.count
      for limit in [0, 1, 3, 8, total, total + 5] {
        let list = WidgetAlertList.rows(overview, limit: limit)
        #expect(list.rows == Array(FiringStrip.rows(overview).prefix(limit)), "\(scenario) limit \(limit)")
        #expect(list.rows.map(\.fingerprint) == overview.alerts.prefix(limit).map(\.fingerprint), "\(scenario)")
        #expect(list.moreCount == total - list.rows.count, "\(scenario)")
        #expect(list.mayBeIncomplete == FiringStrip.decide(overview, viewIsLive: true).mayBeIncomplete,
                "\(scenario)")
      }
    }
  }

  @Test func trimsToLimitAndCountsTheRest() {
    let overview = P.overview(alerts: 10)
    let list = WidgetAlertList.rows(overview, limit: 3)
    #expect(list.rows == Array(overview.alerts.prefix(3)))
    #expect(list.moreCount == 7)
    #expect(!list.mayBeIncomplete)
  }

  @Test func limitAtOrAboveTotalShowsAllWithNoMore() {
    let overview = P.overview(alerts: 2)
    for limit in [2, 8] {
      let list = WidgetAlertList.rows(overview, limit: limit)
      #expect(list.rows == overview.alerts)
      #expect(list.moreCount == 0)
    }
  }

  @Test func negativeLimitClampsToZero() {
    let overview = P.overview(alerts: 4)
    let list = WidgetAlertList.rows(overview, limit: -2)
    #expect(list.rows.isEmpty)
    #expect(list.moreCount == 4)
  }

  @Test func emptyOverview() {
    let list = WidgetAlertList.rows(P.overview(alerts: 0), limit: 3)
    #expect(list.rows.isEmpty)
    #expect(list.moreCount == 0)
    #expect(!list.mayBeIncomplete)
  }

  @Test func atTheContractCapMayBeIncomplete() {
    let list = WidgetAlertList.rows(P.overview(alerts: ContractLimits.overviewAlerts), limit: 8)
    #expect(list.mayBeIncomplete)
    #expect(list.moreCount == ContractLimits.overviewAlerts - 8)
  }
}

@Suite struct WidgetListLimitsTests {
  static let expected: [WidgetTextSize: (medium: Int, large: Int)] = [
    .xSmall: (3, 8), .small: (3, 8), .medium: (3, 8), .large: (3, 8),
    .xLarge: (3, 6), .xxLarge: (3, 6), .xxxLarge: (3, 6),
    .accessibility1: (2, 4), .accessibility2: (2, 4),
    .accessibility3: (1, 3), .accessibility4: (1, 3), .accessibility5: (1, 3),
  ]

  @Test func twelveSizesInDynamicTypeOrder() {
    #expect(WidgetTextSize.allCases.count == 12)
    #expect(WidgetTextSize.allCases == WidgetTextSize.allCases.sorted())
    #expect(WidgetTextSize.xSmall < WidgetTextSize.accessibility5)
  }

  @Test(arguments: WidgetTextSize.allCases)
  func tableForBothFamilies(_ size: WidgetTextSize) throws {
    let row = try #require(Self.expected[size])
    let medium = WidgetAlertList.limit(for: .medium, textSize: size)
    let large = WidgetAlertList.limit(for: .large, textSize: size)
    #expect(medium == row.medium)
    #expect(large == row.large)
    #expect(medium >= 1 && large >= 1)
  }

  @Test func defaultSizeUsesTheWidgetListLimits() {
    #expect(WidgetAlertList.limit(for: .medium, textSize: .large) == WidgetListLimits.medium)
    #expect(WidgetAlertList.limit(for: .large, textSize: .large) == WidgetListLimits.large)
  }
}
