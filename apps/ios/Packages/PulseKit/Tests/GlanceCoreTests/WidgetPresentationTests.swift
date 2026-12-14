import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import GlanceCore

@Suite struct WidgetPresentationTests {
  typealias B = SnapshotBuilders
  typealias P = PresentationBuilders

  @Test func toneRawValuesMatchStatusUI() {
    #expect(GlanceTone.allCases.map(\.rawValue) == ["ok", "warn", "danger", "info", "pending", "neutral"])
  }

  @Test func staleSymbolIsFixed() {
    #expect(WidgetPresentation.staleSymbol == "clock.badge.exclamationmark")
  }

  @Test func copyKeysAreUniqueAndNamespaced() {
    let raw = WidgetCopyKey.allCases.map(\.rawValue)
    #expect(Set(raw).count == raw.count)
    #expect(raw.allSatisfy { $0.hasPrefix("glance.") })
  }

  @Test(arguments: PresentationBuilders.everyState.map(\.0))
  func everyStateHasToneSymbolAndText(_ label: String) throws {
    let state = try #require(P.everyState.first { $0.0 == label }?.1)
    switch WidgetPresentation.make(state).badge {
    case .health(let status):
      if case .current = state {} else { Issue.record("only current uses the health badge") }
      #expect(!status.rawValue.isEmpty)
    case .state(let tone, let symbol, let text):
      #expect(GlanceTone.allCases.contains(tone))
      #expect(!symbol.isEmpty)
      #expect(!text.rawValue.isEmpty)
    }
  }

  @Test func countIsCurrentOnlyForCurrent() {
    for (label, state) in P.everyState {
      let isCurrent = if case .current = state { true } else { false }
      #expect(WidgetPresentation.make(state).countIsCurrent == isCurrent, "\(label)")
    }
  }

  @Test func showsAllClearOnlyForCurrentWithNoRowsAndOkSource() {
    for (label, state) in P.everyState {
      let expected = label == "current(empty)"
      #expect(WidgetPresentation.make(state).showsAllClear == expected, "\(label)")
    }
    // Zero rows but the alert source not ok is never all clear, even if a caller passes it as current.
    #expect(!WidgetPresentation.make(.current(P.snap(alerts: 0, alertsOK: false))).showsAllClear)
    #expect(!WidgetPresentation.make(.stale(P.snap(alerts: 0))).showsAllClear)
  }

  @Test func loadingNeverHasACount() {
    let p = WidgetPresentation.make(.loading)
    #expect(p.firingCount == nil)
    #expect(p.health == nil)
    #expect(p.asOf == nil)
    #expect(p.overview == nil)
  }

  // MARK: - Table rows

  private func expectState(_ p: WidgetPresentation, _ tone: GlanceTone, _ symbol: String, _ key: WidgetCopyKey,
                           sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(p.badge == .state(tone: tone, symbol: symbol, text: key), sourceLocation: sourceLocation)
  }

  private func expectNoValues(_ p: WidgetPresentation, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(p.health == nil && p.firingCount == nil && p.asOf == nil && p.overview == nil,
            sourceLocation: sourceLocation)
    #expect(!p.countIsCurrent && !p.showsStaleGlyph && !p.showsAllClear && p.lastGood == nil,
            sourceLocation: sourceLocation)
  }

  private func expectValues(_ p: WidgetPresentation, _ snap: GlanceSnapshot,
                            sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(p.overview == snap.overview, sourceLocation: sourceLocation)
    #expect(p.firingCount == snap.overview?.alerts.count, sourceLocation: sourceLocation)
    #expect(p.health == snap.overview.map { OverviewSummary.health($0).worst }, sourceLocation: sourceLocation)
    #expect(p.asOf == snap.fetchedAt, sourceLocation: sourceLocation)
  }

  @Test func noValueStates() {
    let notSetUp = WidgetPresentation.make(.notSetUp)
    expectState(notSetUp, .neutral, "plus.circle", .notSetUp)
    expectNoValues(notSetUp)
    let removed = WidgetPresentation.make(.serverRemoved)
    expectState(removed, .warn, "exclamationmark.triangle", .serverRemoved)
    expectNoValues(removed)
    let loading = WidgetPresentation.make(.loading)
    expectState(loading, .pending, "hourglass", .loading)
    expectNoValues(loading)
    let incompatible = WidgetPresentation.make(.incompatible)
    expectState(incompatible, .danger, "arrow.up.circle", .incompatible)
    expectNoValues(incompatible)
  }

  @Test(arguments: [
    (GlanceFetchError?.none, "xmark.circle", WidgetCopyKey.unreachable),
    (.unreachable, "xmark.circle", .unreachable),
    (.timeout, "xmark.circle", .timeout),
    (.certificate, "exclamationmark.octagon", .certificate),
    (.nonPulse, "exclamationmark.triangle", .nonPulse),
    (.server, "exclamationmark.triangle", .serverError),
  ])
  func unreachableByLastError(_ error: GlanceFetchError?, _ symbol: String, _ key: WidgetCopyKey) {
    let without = WidgetState.unreachable(last: WidgetStateBuilders.snap(fetched: nil, overview: nil, error: error))
    let p = WidgetPresentation.make(without)
    expectState(p, .danger, symbol, key)
    expectNoValues(p)

    let snap = P.snap(alerts: 2, error: error)
    let withValues = WidgetPresentation.make(.unreachable(last: snap))
    expectState(withValues, .danger, symbol, key)
    expectValues(withValues, snap)
    #expect(!withValues.countIsCurrent)
    #expect(withValues.showsStaleGlyph)
    #expect(withValues.lastGood == nil)
  }

  @Test func unreachableWithNoSnapshot() {
    let p = WidgetPresentation.make(.unreachable(last: nil))
    expectState(p, .danger, "xmark.circle", .unreachable)
    expectNoValues(p)
  }

  @Test(arguments: [
    (FiringStripState.LastGood.at(SnapshotBuilders.t0), WidgetCopyKey.alertDataNotCurrent),
    (.unparseable, .alertDataNotCurrent),
    (.never, .alertDataUnavailable),
  ])
  func alertDataNotCurrent(_ lastGood: FiringStripState.LastGood, _ key: WidgetCopyKey) {
    let snap = P.snap(alerts: 1, alertsOK: false)
    let p = WidgetPresentation.make(.alertDataNotCurrent(snap, lastGood: lastGood))
    expectState(p, .warn, "exclamationmark.triangle", key)
    expectValues(p, snap)
    #expect(!p.countIsCurrent)
    #expect(p.showsStaleGlyph)
    #expect(!p.showsAllClear)
    #expect(p.lastGood == lastGood)
  }

  @Test func stale() {
    let snap = P.snap(alerts: 3)
    let p = WidgetPresentation.make(.stale(snap))
    expectState(p, .warn, WidgetPresentation.staleSymbol, .stale)
    expectValues(p, snap)
    #expect(!p.countIsCurrent)
    #expect(p.showsStaleGlyph)
    #expect(p.lastGood == nil)
  }

  @Test(arguments: [0, 2])
  func current(_ alerts: Int) throws {
    let snap = P.snap(alerts: alerts)
    let overview = try #require(snap.overview)
    let p = WidgetPresentation.make(.current(snap))
    #expect(p.badge == .health(OverviewSummary.health(overview).worst))
    expectValues(p, snap)
    #expect(p.firingCount == alerts)
    #expect(p.countIsCurrent)
    #expect(!p.showsStaleGlyph)
    #expect(p.showsAllClear == (alerts == 0))
    #expect(p.lastGood == nil)
  }
}

@Suite struct FiringControlValueTests {
  typealias B = SnapshotBuilders
  typealias P = PresentationBuilders

  @Test func currentIsCount() {
    #expect(FiringControlValue.make(.current(P.snap(alerts: 2))) == .count(2))
    #expect(FiringControlValue.make(.current(P.snap(alerts: 0))) == .count(0))
  }

  @Test func staleNotCurrentAndUnreachableWithValuesAreStale() {
    #expect(FiringControlValue.make(.stale(P.snap(alerts: 3))) == .stale(3))
    #expect(FiringControlValue.make(.alertDataNotCurrent(P.snap(alerts: 1, alertsOK: false), lastGood: .never))
      == .stale(1))
    #expect(FiringControlValue.make(.unreachable(last: P.snap(alerts: 4, error: .timeout))) == .stale(4))
  }

  @Test func everythingElseIsUnavailable() {
    let states: [WidgetState] = [.notSetUp, .serverRemoved, .loading, .incompatible, .unreachable(last: nil),
                                 .unreachable(last: P.noValues)]
    for state in states {
      #expect(FiringControlValue.make(state) == .unavailable, "\(state)")
    }
  }

  @Test func everyStateMapsAsTheTableSays() {
    for (label, state) in P.everyState {
      let value = FiringControlValue.make(state)
      switch state {
      case .current(let s): #expect(value == .count(s.overview?.alerts.count ?? -1), "\(label)")
      case .stale(let s), .alertDataNotCurrent(let s, _): #expect(value == .stale(s.overview?.alerts.count ?? -1))
      case .unreachable(let last):
        if let count = last?.overview?.alerts.count { #expect(value == .stale(count), "\(label)") }
        else { #expect(value == .unavailable, "\(label)") }
      case .notSetUp, .serverRemoved, .loading, .incompatible: #expect(value == .unavailable, "\(label)")
      }
    }
  }
}
