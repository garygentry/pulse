import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("FiringStrip")
struct FiringStripTests {
  typealias B = OverviewBuilders

  static let lastSuccess = "2026-08-22T19:00:00Z"
  static let threeRows = [B.alert("c"), B.alert("a", severity: "page", acked: true), B.alert("b", acked: false)]

  struct Row: Sendable, CustomTestStringConvertible {
    let ok: Bool
    let viewIsLive: Bool
    let lastSuccess: String?
    let rowCount: Int
    let notice: FiringStripState.Notice
    var testDescription: String {
      "ok=\(ok) live=\(viewIsLive) lastSuccess=\(lastSuccess ?? "nil") rows=\(rowCount)"
    }
  }

  nonisolated static let table: [Row] = {
    let at = FiringStripState.Notice.notCurrent(.at(Date(timeIntervalSince1970: 1_787_425_200)))
    return [
      Row(ok: true, viewIsLive: true, lastSuccess: lastSuccess, rowCount: 0, notice: .noFiringAlerts),
      Row(ok: true, viewIsLive: true, lastSuccess: nil, rowCount: 0, notice: .noFiringAlerts),
      Row(ok: true, viewIsLive: true, lastSuccess: lastSuccess, rowCount: 3, notice: .none),
      Row(ok: false, viewIsLive: true, lastSuccess: lastSuccess, rowCount: 0, notice: at),
      Row(ok: false, viewIsLive: true, lastSuccess: lastSuccess, rowCount: 3, notice: at),
      Row(ok: false, viewIsLive: true, lastSuccess: nil, rowCount: 0, notice: .notCurrent(.never)),
      Row(ok: false, viewIsLive: true, lastSuccess: nil, rowCount: 3, notice: .notCurrent(.never)),
      Row(ok: true, viewIsLive: false, lastSuccess: lastSuccess, rowCount: 0, notice: at),
      Row(ok: true, viewIsLive: false, lastSuccess: lastSuccess, rowCount: 3, notice: at),
      Row(ok: false, viewIsLive: true, lastSuccess: "yesterday", rowCount: 3, notice: .notCurrent(.unparseable)),
    ]
  }()

  @Test("Every row of the decision table", arguments: table)
  func decisionTable(_ row: Row) {
    let rows = Array(Self.threeRows.prefix(row.rowCount))
    let snapshot = B.snapshot(alerts: rows, alertSource: B.source(ok: row.ok, lastSuccess: row.lastSuccess))
    let state = FiringStrip.decide(snapshot, viewIsLive: row.viewIsLive)
    #expect(state.notice == row.notice)
    #expect(state.rows == rows)
  }

  @Test("No firing alerts is never produced when the source is not ok or the view is not live")
  func neverNoFiringWhenNotCurrent() {
    for ok in [false, true] {
      for live in [false, true] where !(ok && live) {
        for lastSuccess in [nil, Self.lastSuccess, "garbage"] as [String?] {
          for count in [0, 3] {
            let snapshot = B.snapshot(alerts: Array(Self.threeRows.prefix(count)),
                                      alertSource: B.source(ok: ok, lastSuccess: lastSuccess))
            let notice = FiringStrip.decide(snapshot, viewIsLive: live).notice
            #expect(notice != .noFiringAlerts, "ok=\(ok) live=\(live) rows=\(count)")
            #expect(notice != .none)
          }
        }
      }
    }
  }

  @Test("Rows are returned in server order with acked count and completeness")
  func rowsAndCounts() {
    let state = FiringStrip.decide(B.snapshot(alerts: Self.threeRows), viewIsLive: true)
    #expect(state.rows.map(\.fingerprint) == ["c", "a", "b"])
    #expect(FiringStrip.rows(B.snapshot(alerts: Self.threeRows)).map(\.fingerprint) == ["c", "a", "b"])
    #expect(state.ackedCount == 1)
    #expect(!state.mayBeIncomplete)
    let full = (0..<ContractLimits.overviewAlerts).map { B.alert("\($0)") }
    #expect(FiringStrip.decide(B.snapshot(alerts: full), viewIsLive: true).mayBeIncomplete)
  }

  @Test("detailText for at, unparseable and never")
  func detailText() {
    let clock = EstateClock(timezone: "UTC", fallback: false)
    let date = Date(timeIntervalSince1970: 1_772_366_400)
    #expect(FiringStrip.detailText(.at(date), clock: clock) == "Last good " + clock.format(date))
    #expect(FiringStrip.detailText(.at(date), clock: clock) == "Last good 2026-03-01 12:00:00 UTC")
    #expect(FiringStrip.detailText(.unparseable, clock: clock) == "Last good time unavailable")
    #expect(FiringStrip.detailText(.never, clock: clock) == "No successful observation")
  }

  @Test("The pinned strings")
  func pinnedStrings() {
    #expect(FiringStrip.noFiringAlertsText == "No firing alerts")
    #expect(FiringStrip.alertStateStaleText == "Alert state unavailable or stale")
    #expect(FiringStrip.noSuccessfulObservationText == "No successful observation")
    #expect(FiringStrip.lastGoodUnavailableText == "Last good time unavailable")
  }
}
