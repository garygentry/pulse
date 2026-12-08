import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing

/// Alerts fixtures and synthesised payloads for the badge suite.
enum BadgeFixtures {
  static func fixture(_ scenario: String) throws -> AlertsPayload {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.alerts.rawValue, kind: .response, scenario: scenario)
    return try JSONDecoder().decode(AlertsPayload.self, from: catalog.data(for: entry))
  }

  static func availability(_ state: String) -> DataAvailability {
    DataAvailability(lastGoodAt: nil, message: nil, source: OpenEnum(rawValue: "alertmanager-alerts"),
                     state: OpenEnum(rawValue: state))
  }

  static func alert(_ fingerprint: String, name: String = "ExampleHostDown", state: String = "firing") -> ActiveAlert {
    ActiveAlert(ack: nil, annotations: [:], fingerprint: fingerprint, group: nil, historyRef: nil, inhibitedBy: [],
                labels: ["alertname": name], name: name, receivers: [], severity: "critical", silencedBy: [],
                startsAt: "2026-01-01T00:00:00.000Z", state: OpenEnum(rawValue: state), target: nil)
  }

  static func payload(_ alerts: [ActiveAlert], state: String = "current") -> AlertsPayload {
    AlertsPayload(alertmanager: availability(state), alerts: alerts, generatedAt: "2026-01-01T00:00:00.000Z",
                  rules: [], silences: [], vmalert: availability("current"))
  }
}

@Suite("BadgeCount.corrected")
struct BadgeCountTests {
  @Test("Fixtures give the server's count", arguments: [
    ("typical", 2 as Int?), ("empty", 0), ("max-size", 1024),
    ("unknown-enum-availability-state", nil), ("all-optional", nil),
  ])
  func fixtures(_ scenario: String, _ expected: Int?) throws {
    #expect(BadgeCount.corrected(from: try BadgeFixtures.fixture(scenario)) == expected)
  }

  @Test("Every non-current availability leaves the badge unchanged",
        arguments: ["stale", "unavailable", "not-configured", "future-value"])
  func nonCurrent(_ state: String) {
    #expect(BadgeCount.corrected(from: BadgeFixtures.payload([BadgeFixtures.alert("0000000000000001")],
                                                             state: state)) == nil)
  }

  @Test("Silenced and inhibited alerts are not counted")
  func silencedAndInhibited() {
    let payload = BadgeFixtures.payload([
      BadgeFixtures.alert("0000000000000001"),
      BadgeFixtures.alert("0000000000000002", state: "silenced"),
      BadgeFixtures.alert("0000000000000003", state: "inhibited"),
    ])
    #expect(BadgeCount.corrected(from: payload) == 1)
  }

  @Test("A firing DeadMansSwitch is not counted")
  func heartbeatExcluded() {
    let payload = BadgeFixtures.payload([BadgeFixtures.alert("0000000000000001", name: "DeadMansSwitch")])
    #expect(BadgeCount.corrected(from: payload) == 0)
    #expect(BadgeCount.heartbeatAlertName == "DeadMansSwitch")
  }

  @Test("Other names are counted, including Watchdog and a case variant", arguments: ["Watchdog", "deadmansswitch"])
  func otherNamesCounted(_ name: String) {
    #expect(BadgeCount.corrected(from: BadgeFixtures.payload([BadgeFixtures.alert("0000000000000001", name: name)]))
            == 1)
  }

  @Test("An unknown alert state is not counted")
  func unknownStateExcluded() {
    let payload = BadgeFixtures.payload([
      BadgeFixtures.alert("0000000000000001", state: "future-value"),
      BadgeFixtures.alert("0000000000000002"),
    ])
    #expect(BadgeCount.corrected(from: payload) == 1)
  }

  @Test("1100 firing alerts are capped at 1024")
  func capped() {
    let alerts = (0..<1100).map { BadgeFixtures.alert(String(format: "%016x", $0)) }
    #expect(BadgeCount.corrected(from: BadgeFixtures.payload(alerts)) == PushLimits.badgeAlertCap)
    #expect(PushLimits.badgeAlertCap == 1024)
  }
}
