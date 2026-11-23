import Foundation
import PulseKit

/// The contract's list caps that a screen renders. Pinned to the web's `CONTRACT_LIMITS` by the parity file.
public enum ContractLimits {
  /// `AlertsPayload.alerts`, `.rules`, `.silences`.
  public static let alerts = 1024, rules = 2048, silences = 1024
  /// `OverviewSnapshotV2.hosts`, services summed over hosts, `.alerts`, per-target `activeAlerts`.
  public static let overviewHosts = 100, overviewServices = 300, overviewAlerts = 1024, targetActiveAlerts = 1024
  /// `.signals`, `.recentChecks` (never marked), per-target `checks`, host `addresses`.
  public static let signals = 4096, recentChecks = 2048, targetChecks = 2048, hostAddresses = 64
  /// `EstatePayload.liveTargets`, `findings.value.findings`, `declaredVersusScraped.value`.
  public static let liveTargets = 2048, findings = 1024, declaredVersusScraped = 4096
  /// `TimelinePayload.targets`, `.domains`, `.checkHistory.endpoints`.
  public static let timelineTargets = 2048, timelineDomains = 512, checkEndpoints = 511
}
