import AppShell
import Foundation
import MonitoringCore
import PulseKit
import SwiftUI
import Testing
@testable import Monitoring

@MainActor
@Suite("Shared Monitoring components")
struct SharedComponentTests {
  @Test func derivationMemoHitsAndMisses() {
    let memo = DerivationMemo<Int, String>()
    var computed = 0
    let first = memo.value(for: 1) { computed += 1; return "one" }
    let hit = memo.value(for: 1) { computed += 1; return "other" }
    #expect(first == "one")
    #expect(hit == "one")
    #expect(computed == 1)
    let miss = memo.value(for: 2) { computed += 1; return "two" }
    #expect(miss == "two")
    #expect(computed == 2)
    let back = memo.value(for: 1) { computed += 1; return "one again" }
    #expect(back == "one again", "only one pair is stored")
    #expect(computed == 3)
  }

  @Test func viewValueGateTerminalErrors() {
    typealias Gate = ViewValueGate<Int, EmptyView>
    #expect(!Gate.isTerminal(.notReady))
    #expect(!Gate.isTerminal(.cancelled))
    #expect(Gate.isTerminal(.timeout))
    #expect(Gate.isTerminal(.unreachable(.offline)))
    #expect(Gate.isTerminal(.certificateUntrusted))
    #expect(Gate.isTerminal(.server(status: 500, code: .known(.internalError), message: "", retryAfter: nil)))
    #expect(Gate.isTerminal(.bundle(kind: .known(.missing), message: "")))
  }

  @Test func partStateMessage() {
    let date = Date(timeIntervalSince1970: 1_772_366_400)
    #expect(PartState.current.message == nil)
    #expect(PartState.notConfigured.message == nil)
    #expect(PartState.stale(lastGoodAt: date, message: "slow").message == "slow")
    #expect(PartState.unavailable(lastGoodAt: nil, message: "down").message == "down")
    #expect(PartState.unavailable(lastGoodAt: nil, message: nil).message == nil)
    #expect(PartState.stale(lastGoodAt: nil, message: nil).availability == .known(.stale))
    #expect(PartState.notConfigured.availability == .known(.notConfigured))
  }

  @Test func incompleteMarkerThreshold() {
    #expect(!IncompleteMarker.isShown(count: 1023, cap: ContractLimits.alerts))
    #expect(IncompleteMarker.isShown(count: 1024, cap: ContractLimits.alerts))
    #expect(!IncompleteMarker.isShown(count: 0, cap: 0))
    for count in [0, 1, 1023, 1024, 1025] {
      #expect(IncompleteMarker.isShown(count: count, cap: 1024)
        == ListCompleteness.mayBeIncomplete(count: count, cap: 1024))
    }
  }

  @Test func partMarkerTimes() {
    let date = Date(timeIntervalSince1970: 1_772_366_400)
    let utc = EstateClock(timezone: "UTC", fallback: false)
    #expect(PartMarker.lastGoodText(nil, clock: utc) == "time unknown")
    #expect(PartMarker.lastGoodText(date, clock: utc) == "2026-03-01 12:00:00 UTC")
    #expect(PartMarker.lastGoodText(date, clock: .utc)
      == "2026-03-01 12:00:00 UTC (TZ not configured — showing UTC)")
    #expect(MonitoringStrings.partHeadline(.current, source: nil, at: "x") == nil)
    let stale = MonitoringStrings.partHeadline(.stale(lastGoodAt: date, message: nil),
                                               source: MonitoringStrings.sourceAlertmanager, at: "t")
    #expect(stale.map { String(localized: $0) } == "Alertmanager data is stale — last updated t")
    let unnamed = MonitoringStrings.partHeadline(.notConfigured, source: nil, at: "t")
    #expect(unnamed.map { String(localized: $0) } == "This source is not configured")
  }

  @Test func emptyListKinds() {
    typealias Kind = EmptyListView.Kind
    #expect(Kind.empty(.noRules) == Kind.empty(.noRules))
    #expect(Kind.empty(.noRules) != Kind.empty(.noSilences))
    #expect(Kind.filteredEmpty(activeFilterCount: 2) != Kind.filteredEmpty(activeFilterCount: 1))
    let unavailable = Kind.unavailable(title: MonitoringStrings.alertStateStale, message: MonitoringStrings.timeUnknown)
    #expect(unavailable == Kind.unavailable(title: MonitoringStrings.alertStateStale,
                                            message: MonitoringStrings.timeUnknown))
    #expect(unavailable != Kind.empty(.noRules))
    for reason in EmptyReason.allCases {
      #expect(!String(localized: MonitoringStrings.emptyTitle(reason)).isEmpty, "\(reason)")
    }
    #expect(String(localized: MonitoringStrings.emptyTitle(.noFiringAlerts)) == "No firing alerts")
    #expect(String(localized: MonitoringStrings.emptyTitle(.noTargetAlerts))
      == "No firing alerts attributed to this target.")
  }

  @Test func ageSpokenText() {
    let now = Date(timeIntervalSince1970: 1_772_366_400)
    #expect(AgeText.spokenAge(startsAt: "2026-03-01T11:55:00Z", now: now) == "5 minutes ago")
    #expect(AgeText.spokenAge(startsAt: "not-a-time", now: now) == "—")
  }
}
