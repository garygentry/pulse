import Foundation
import GlanceCore
import PulseKit
import Testing
import WidgetKit
@testable import GlanceWidgetsUI

/// Every widget element's tap URL: Home, Firing or the alert for a usable server (each with `server=` and
/// `via=glance`), Settings for a removed server, onboarding when nothing is set up.
@Suite("Widget tap URLs")
struct WidgetTapURLTests {
  typealias F = WidgetUIFixtures
  static let key = EngineFixtures.key.description
  static let homeURL = "pulse://open/home?server=\(key)&via=glance"
  static let firing = "pulse://open/alerts?tab=firing&server=\(key)&via=glance"
  static let settings = "pulse://open/settings"
  static let onboarding = "pulse://open/onboarding"

  static func entry(_ state: WidgetState, server: GlanceServerKey? = EngineFixtures.key) -> GlanceEntry {
    GlanceEntry(date: F.now, state: state, server: server, nickname: "Example", isPinnedElsewhere: false)
  }

  static let current = entry(.current(F.snap(alerts: 3)))

  @Test("Medium and large backgrounds open Home")
  func listFamilyBackground() {
    for family in [WidgetFamily.systemMedium, .systemLarge] {
      #expect(WidgetTapTargets.background(for: Self.current, family: family)?.absoluteString == Self.homeURL)
    }
  }

  @Test("Small and accessory families open Firing")
  func singleTargetFamilies() {
    for family in [WidgetFamily.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline] {
      #expect(WidgetTapTargets.background(for: Self.current, family: family)?.absoluteString == Self.firing)
    }
  }

  @Test("Count and +N more open Firing")
  func countAndMore() {
    #expect(WidgetTapTargets.count(for: Self.current)?.absoluteString == Self.firing)
    #expect(WidgetTapTargets.more(for: Self.current)?.absoluteString == Self.firing)
  }

  @Test("A row opens its alert")
  func rowOpensAlert() {
    let row = F.alert(7)
    #expect(WidgetTapTargets.row(row, for: Self.current)?.absoluteString
      == "pulse://open/alert?fp=\(row.fingerprint)&server=\(Self.key)&via=glance")
  }

  @Test("Every server URL carries server= and ends with via=glance")
  func serverAndVia() throws {
    let urls = [WidgetTapTargets.background(for: Self.current, family: .systemMedium),
                WidgetTapTargets.background(for: Self.current, family: .systemSmall),
                WidgetTapTargets.count(for: Self.current), WidgetTapTargets.more(for: Self.current),
                WidgetTapTargets.row(F.alert(1), for: Self.current)]
    for url in urls {
      let text = try #require(url).absoluteString
      #expect(text.contains("server=\(Self.key)"))
      #expect(text.hasSuffix("&via=glance"))
    }
  }

  @Test("Stale, unreachable and not-current states keep the server routes")
  func otherStatesKeepRoutes() {
    for state: WidgetState in [.stale(F.snap(alerts: 2, fetchedAgo: 2520)), .unreachable(last: nil), .loading,
                               .incompatible, .alertDataNotCurrent(F.snap(alerts: 1, alertsOK: false), lastGood: .never)] {
      let entry = Self.entry(state)
      #expect(WidgetTapTargets.background(for: entry, family: .systemLarge)?.absoluteString == Self.homeURL)
      #expect(WidgetTapTargets.count(for: entry)?.absoluteString == Self.firing)
    }
  }

  @Test("A removed server opens Settings from every element and family")
  func removedOpensSettings() {
    let entry = Self.entry(.serverRemoved, server: nil)
    for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge, .accessoryCircular,
                   .accessoryRectangular, .accessoryInline] {
      #expect(WidgetTapTargets.background(for: entry, family: family)?.absoluteString == Self.settings)
    }
    #expect(WidgetTapTargets.count(for: entry)?.absoluteString == Self.settings)
    #expect(WidgetTapTargets.more(for: entry)?.absoluteString == Self.settings)
    #expect(WidgetTapTargets.row(F.alert(1), for: entry)?.absoluteString == Self.settings)
  }

  @Test("Nothing set up opens onboarding from every element and family")
  func notSetUpOpensOnboarding() {
    let entry = Self.entry(.notSetUp, server: nil)
    for family in [WidgetFamily.systemSmall, .systemMedium, .systemLarge, .accessoryCircular,
                   .accessoryRectangular, .accessoryInline] {
      #expect(WidgetTapTargets.background(for: entry, family: family)?.absoluteString == Self.onboarding)
    }
    #expect(WidgetTapTargets.count(for: entry)?.absoluteString == Self.onboarding)
    #expect(WidgetTapTargets.more(for: entry)?.absoluteString == Self.onboarding)
    #expect(WidgetTapTargets.row(F.alert(1), for: entry)?.absoluteString == Self.onboarding)
  }

  @Test("A fingerprint the grammar refuses falls back to Firing")
  func oversizeFingerprintFallsBack() {
    for fingerprint in [String(repeating: "a", count: 300), "ABCDEF0123456789", "0123"] {
      let row = OverviewAlertSummary(acked: nil, fingerprint: fingerprint, name: "ExampleAlert",
                                     severity: OpenEnum(rawValue: "critical"), startsAt: "2026-01-01T00:00:00Z",
                                     summary: nil, target: nil)
      #expect(GlanceRoute.alert(fingerprint: fingerprint, server: EngineFixtures.key).url == nil)
      #expect(WidgetTapTargets.row(row, for: Self.current)?.absoluteString == Self.firing)
    }
  }

  @Test("No server and no fixed route gives no URL")
  func noServerNoURL() {
    let entry = Self.entry(.loading, server: nil)
    #expect(WidgetTapTargets.background(for: entry, family: .systemSmall) == nil)
    #expect(WidgetTapTargets.count(for: entry) == nil)
    #expect(WidgetTapTargets.row(F.alert(1), for: entry) == nil)
  }
}
