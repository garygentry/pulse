import Foundation
import PulseKit

/// What the Overview firing strip shows.
public struct FiringStripState: Sendable, Equatable {
  public enum Notice: Sendable, Equatable {
    /// Alert evidence current and rows present.
    case none
    /// Current and empty: "No firing alerts". Only ever produced when alert evidence is current.
    case noFiringAlerts
    /// "Alert state unavailable or stale", with the last-good detail. Rows (retained context) still show.
    case notCurrent(LastGood)
  }

  public enum LastGood: Sendable, Equatable {
    /// "Last good <estate time>".
    case at(Date)
    /// `lastSuccess` present but unparseable: "Last good time unavailable".
    case unparseable
    /// `lastSuccess` null: "No successful observation" (the source never succeeded).
    case never
  }

  /// `snapshot.alerts`, server order, exactly as given (no sort, no dedupe).
  public let rows: [OverviewAlertSummary]
  public let notice: Notice
  /// Rows with `acked == true`.
  public let ackedCount: Int
  /// `ListCompleteness.mayBeIncomplete(count: rows.count, cap: ContractLimits.overviewAlerts)`.
  public let mayBeIncomplete: Bool

  public init(rows: [OverviewAlertSummary], notice: Notice, ackedCount: Int, mayBeIncomplete: Bool) {
    self.rows = rows
    self.notice = notice
    self.ackedCount = ackedCount
    self.mayBeIncomplete = mayBeIncomplete
  }
}

/// The Overview firing strip decision.
public enum FiringStrip {
  public static let noFiringAlertsText = "No firing alerts"
  public static let alertStateStaleText = "Alert state unavailable or stale"
  public static let noSuccessfulObservationText = "No successful observation"
  public static let lastGoodUnavailableText = "Last good time unavailable"

  /// The strip's rows: `snapshot.alerts` in server order.
  public static func rows(_ snapshot: OverviewSnapshotV2) -> [OverviewAlertSummary] { snapshot.alerts }

  /// - Parameter viewIsLive: the overview is shown live, not stale (the connection state). Alert evidence is
  ///   current only when this is true and the alert source reports ok.
  public static func decide(_ snapshot: OverviewSnapshotV2, viewIsLive: Bool) -> FiringStripState {
    let rows = rows(snapshot)
    let source = snapshot.sources.alerts
    let notice: FiringStripState.Notice
    if !(viewIsLive && source.ok) {
      let lastGood: FiringStripState.LastGood
      if let raw = source.lastSuccess {
        lastGood = raw.date.map(FiringStripState.LastGood.at) ?? .unparseable
      } else {
        lastGood = .never
      }
      notice = .notCurrent(lastGood)
    } else if rows.isEmpty {
      notice = .noFiringAlerts
    } else {
      notice = .none
    }
    return FiringStripState(
      rows: rows,
      notice: notice,
      ackedCount: rows.count { $0.acked == true },
      mayBeIncomplete: ListCompleteness.mayBeIncomplete(count: rows.count, cap: ContractLimits.overviewAlerts)
    )
  }

  /// The detail line shown under the not-current notice.
  public static func detailText(_ lastGood: FiringStripState.LastGood, clock: EstateClock) -> String {
    switch lastGood {
    case .at(let date): "Last good " + clock.format(date)
    case .unparseable: lastGoodUnavailableText
    case .never: noSuccessfulObservationText
    }
  }
}
