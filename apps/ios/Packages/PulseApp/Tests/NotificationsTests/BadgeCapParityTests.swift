import MonitoringCore
import NotificationsCore
import PulseKit
import Testing

/// NotificationsCore cannot import MonitoringCore, so it mirrors two of its constants; these pin the mirrors.
@Suite("Badge cap and heartbeat parity")
struct BadgeCapParityTests {
  @Test("The push badge cap equals the alerts contract limit")
  func capMatchesContractLimit() {
    #expect(PushLimits.badgeAlertCap == ContractLimits.alerts)
  }

  @Test("The badge heartbeat name equals the firing list's")
  func heartbeatNameMatches() {
    #expect(BadgeCount.heartbeatAlertName == FiringList.heartbeatAlertName)
  }
}
