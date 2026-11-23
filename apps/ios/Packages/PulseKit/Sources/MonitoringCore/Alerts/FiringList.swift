import Foundation
import PulseKit

/// The Firing tab's rows.
public enum FiringList {
  /// The heartbeat alert name used when no rule is marked deadman.
  public static let heartbeatAlertName = "DeadMansSwitch"

  /// `payload.alerts` unchanged: server order, heartbeat, silenced and inhibited rows included.
  public static func rows(_ payload: AlertsPayload) -> [ActiveAlert] {
    payload.alerts
  }

  /// Names of rules with `deadman == true`, or `[heartbeatAlertName]` when there are none.
  public static func heartbeatNames(_ payload: AlertsPayload) -> Set<String> {
    let names = Set(payload.rules.lazy.filter(\.deadman).map(\.name))
    return names.isEmpty ? [heartbeatAlertName] : names
  }

  /// Rows passing `selection`, in server order. Builds one rule index for the whole pass.
  public static func visibleRows(_ payload: AlertsPayload, selection: FacetSelection) -> [ActiveAlert] {
    if selection.isEmpty { return rows(payload) }
    let families = RuleFamilyIndex(payload.rules)
    return payload.alerts.filter { AlertFacets.matches($0, selection, families: families) }
  }

  /// Whether the alert list may have been capped by the server.
  public static func mayBeIncomplete(_ payload: AlertsPayload) -> Bool {
    ListCompleteness.mayBeIncomplete(count: payload.alerts.count, cap: ContractLimits.alerts)
  }
}
