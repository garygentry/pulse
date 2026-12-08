import Foundation
import PulseKit
import PulseMock
import Testing
@testable import NotificationsCore

/// Loads push-payload fixtures as the `userInfo` the system would deliver, and builds hand-made payloads.
enum PayloadFixtures {
  /// A fixed delivery time; the interpreter never reads a clock.
  static let deliveredAt = Date(timeIntervalSince1970: 1_800_000_000)

  static func userInfo(_ scenario: String) throws -> [AnyHashable: Any] {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: "push-payload", kind: .payload, scenario: scenario)
    return try userInfo(data: catalog.data(for: entry), scenario: scenario)
  }

  static func userInfo(data: Data, scenario: String) throws -> [AnyHashable: Any] {
    let object = try JSONSerialization.jsonObject(with: data)
    guard let dictionary = object as? [String: Any] else { throw FixtureShapeError(scenario: scenario) }
    return dictionary.reduce(into: [:]) { $0[AnyHashable($1.key)] = $1.value }
  }

  /// Every push-payload entry, for the "never undecodable" sweep.
  static func allEntries() -> [FixtureEntry] {
    ((try? FixtureCatalog.entries()) ?? []).filter { $0.group == "push-payload" }
  }

  static func interpret(_ scenario: String) throws -> InterpretedNotification {
    PayloadInterpreter.interpret(userInfo: try userInfo(scenario), deliveredAt: deliveredAt)
  }

  static func interpret(_ userInfo: [AnyHashable: Any]) -> InterpretedNotification {
    PayloadInterpreter.interpret(userInfo: userInfo, deliveredAt: deliveredAt)
  }

  /// A hand-built, contract-shaped payload. `nil` arguments omit the member.
  static func payload(
    kind: String = "alert", v: Any = 1, title: String = "ExampleHostDown", body: String = "host.example.com is down",
    screen: String = "alert", targetFingerprint: String? = "0000000000000001",
    alertFingerprint: String? = "0000000000000001", severity: String = "critical", status: String = "firing",
    includeAlert: Bool = true, collapseId: String? = "a-0000000000000001"
  ) -> [AnyHashable: Any] {
    var target: [String: Any] = ["screen": screen]
    if let targetFingerprint { target["fingerprint"] = targetFingerprint }
    var pulse: [String: Any] = ["v": v, "kind": kind, "target": target]
    if let collapseId { pulse["collapseId"] = collapseId }
    if includeAlert {
      var alert: [String: Any] = ["severity": severity, "status": status]
      if let alertFingerprint { alert["fingerprint"] = alertFingerprint }
      pulse["alert"] = alert
    }
    if kind == "summary" {
      pulse["summary"] = ["group": "g-0000000000000001", "firing": 2, "resolved": 1, "severity": "critical"]
    }
    let aps: [String: Any] = ["alert": ["title": title, "body": body], "category": "PULSE_ALERT_FIRING", "badge": 3]
    return ["aps": aps, "pulse": pulse]
  }

  struct FixtureShapeError: Error { let scenario: String }
}
