import Foundation
import GlanceCore
import MonitoringCore
import PulseKit
import StatusUI
import Testing
@testable import GlanceWidgetsUI

/// Overviews with alerts and one value of every `WidgetState` shape, for the widget presentation suites.
enum WidgetUIFixtures {
  static let now = EngineFixtures.now

  static func alert(_ index: Int, target: TargetRef? = nil) -> OverviewAlertSummary {
    OverviewAlertSummary(acked: nil, fingerprint: String(format: "%016x", index), name: "ExampleAlert\(index)",
                         severity: OpenEnum(rawValue: "critical"), startsAt: "2026-01-01T00:00:00Z", summary: nil,
                         target: target)
  }

  static func overview(alerts count: Int, alertsOK: Bool = true) -> OverviewSnapshotV2 {
    let base = EngineFixtures.overview()
    let source = SourceHealthCompat(error: nil, lastSuccess: "2026-01-01T00:00:00Z", ok: alertsOK)
    return OverviewSnapshotV2(
      alertCounts: AlertCounts(firing: count, inhibited: 0, silenced: 0), alerts: (0..<count).map { alert($0) },
      appVersion: base.appVersion, coverage: base.coverage, engine: base.engine, estate: base.estate,
      generatedAt: base.generatedAt, hosts: base.hosts, recentChecks: base.recentChecks, signals: base.signals,
      sources: OverviewSources(alerts: source, checks: base.sources.checks, metrics: base.sources.metrics))
  }

  static func snap(alerts count: Int, alertsOK: Bool = true, fetchedAgo: TimeInterval = 0,
                   error: GlanceFetchError? = nil) -> GlanceSnapshot {
    GlanceSnapshot(server: EngineFixtures.key, fetchedAt: now.addingTimeInterval(-fetchedAgo),
                   lastAttemptAt: now, overview: overview(alerts: count, alertsOK: alertsOK), lastError: error,
                   writer: .widget)
  }

  static let noValues = GlanceSnapshot(server: EngineFixtures.key, fetchedAt: nil, lastAttemptAt: now,
                                       overview: nil, lastError: .unreachable, writer: .widget)

  /// One of each `WidgetState` shape (every case, every unreachable error), labelled.
  static var everyState: [(String, WidgetState)] {
    [("notSetUp", .notSetUp), ("serverRemoved", .serverRemoved), ("loading", .loading),
     ("incompatible", .incompatible), ("unreachable(nil)", .unreachable(last: nil)),
     ("unreachable(timeout)", .unreachable(last: snap(alerts: 2, error: .timeout))),
     ("unreachable(certificate)", .unreachable(last: snap(alerts: 2, error: .certificate))),
     ("unreachable(nonPulse)", .unreachable(last: snap(alerts: 2, error: .nonPulse))),
     ("unreachable(server)", .unreachable(last: snap(alerts: 2, error: .server))),
     ("alertDataNotCurrent(at)", .alertDataNotCurrent(snap(alerts: 1, alertsOK: false), lastGood: .at(now))),
     ("alertDataNotCurrent(never)", .alertDataNotCurrent(snap(alerts: 0, alertsOK: false), lastGood: .never)),
     ("stale", .stale(snap(alerts: 3, fetchedAgo: 2520))), ("current(empty)", .current(snap(alerts: 0))),
     ("current(rows)", .current(snap(alerts: 2)))]
  }

  static func text(_ resource: LocalizedStringResource) -> String { String(localized: resource) }
}

@Suite("Widget state presentation")
struct WidgetPresentationTests {
  typealias F = WidgetUIFixtures

  @Test("Every widget state has a distinct (symbol, text) pair")
  func distinctPairs() {
    let pairs = F.everyState.map { name, state -> (String, String) in
      let badge = WidgetStatePresentation.badge(for: state, now: F.now)
      return (name, "\(badge.symbol)|\(F.text(badge.label))")
    }
    var seen: [String: String] = [:]
    for (name, pair) in pairs {
      #expect(seen[pair] == nil, "\(name) and \(seen[pair] ?? "") share \(pair)")
      seen[pair] = name
      #expect(!pair.hasSuffix("|"), "\(name) has no text")
    }
  }

  @Test("Loading never shows a count")
  func loadingHasNoCount() {
    let badge = WidgetStatePresentation.badge(for: .loading, now: F.now)
    #expect(F.text(badge.label) == "Loading")
    #expect(WidgetStatePresentation.lastCount(for: .loading) == nil)
    #expect(WidgetPresentation.make(.loading).firingCount == nil)
    #expect(!F.text(badge.label).contains("0"))
  }

  @Test("Alert data not current with nothing firing is never All clear")
  func notCurrentIsNeverAllClear() {
    for lastGood in [FiringStripState.LastGood.at(F.now), .never, .unparseable] {
      let state = WidgetState.alertDataNotCurrent(F.snap(alerts: 0, alertsOK: false), lastGood: lastGood)
      let text = F.text(WidgetStatePresentation.badge(for: state, now: F.now).label)
      #expect(text != F.text(GlanceWidgetsStrings.stateAllClear))
      #expect(text.hasPrefix("Alert data"))
    }
  }

  @Test("A current state without host evidence is not All clear")
  func currentWithoutHostsIsNotAllClear() {
    let text = F.text(WidgetStatePresentation.badge(for: .current(F.snap(alerts: 0)), now: F.now).label)
    #expect(text != F.text(GlanceWidgetsStrings.stateAllClear))
  }

  @Test("A current state with firing alerts says how many")
  func currentFiringCount() {
    let badge = WidgetStatePresentation.badge(for: .current(F.snap(alerts: 2)), now: F.now)
    #expect(F.text(badge.label) == "2 firing")
    #expect(WidgetStatePresentation.lastCount(for: .current(F.snap(alerts: 2))) == nil)
    #expect(WidgetStatePresentation.lastCount(for: .stale(F.snap(alerts: 3))) == 3)
  }

  @Test("The stale glyph is shown exactly for stale")
  func staleGlyph() {
    for (name, state) in F.everyState {
      let glyph = WidgetStatePresentation.staleGlyph(for: state)
      if case .stale = state {
        #expect(glyph == WidgetPresentation.staleSymbol, "\(name)")
      } else {
        #expect(glyph == nil, "\(name)")
      }
    }
  }

  @Test("Badge tones come from GlanceCore's presentation, mapped by raw value")
  func toneMapping() {
    for tone in GlanceTone.allCases {
      #expect(WidgetStatePresentation.tone(tone).rawValue == tone.rawValue)
    }
    #expect(WidgetStatePresentation.badge(for: .loading, now: F.now).tone == .pending)
    #expect(WidgetStatePresentation.badge(for: .stale(F.snap(alerts: 1)), now: F.now).tone == .warn)
  }

  @Test("As of shows the time on the same day and the date otherwise")
  func asOf() throws {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
    let noon = F.now.addingTimeInterval(12 * 3600)
    #expect(AsOfLabel.time(fetchedAt: nil, now: noon, calendar: calendar) == nil)
    let sameDay = try #require(AsOfLabel.time(fetchedAt: noon.addingTimeInterval(-60), now: noon,
                                              calendar: calendar))
    let otherDay = try #require(AsOfLabel.time(fetchedAt: noon.addingTimeInterval(-3 * 86_400), now: noon,
                                               calendar: calendar))
    #expect(sameDay == noon.addingTimeInterval(-60).formatted(date: .omitted, time: .shortened))
    #expect(otherDay == noon.addingTimeInterval(-3 * 86_400).formatted(date: .abbreviated, time: .shortened))
  }
}
