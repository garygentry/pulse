import Foundation
import PulseKit
import PulseMock
import Testing
@testable import MonitoringCore

/// Alerts fixtures and small synthetic alert values for the Alerts unit suites.
enum AlertsBuilders {
  /// The alerts response fixture for `scenario`, decoded.
  static func fixture(_ scenario: String) throws -> AlertsPayload {
    let catalog = try FixtureCatalog.locate()
    let entry = try catalog.entry(operation: ContractOperation.alerts.rawValue, kind: .response, scenario: scenario)
    return try JSONDecoder().decode(AlertsPayload.self, from: catalog.data(for: entry))
  }

  static func availability() -> DataAvailability {
    DataAvailability(lastGoodAt: nil, message: nil, source: OpenEnum(rawValue: "alertmanager-alerts"),
                     state: OpenEnum(rawValue: "current"))
  }

  static func host(_ id: String) -> TargetRef { TargetRef(id: id, kind: .known(.host)) }
  static func service(_ id: String) -> TargetRef { TargetRef(id: id, kind: .known(.service)) }
  static func endpoint(_ id: String) -> TargetRef { TargetRef(id: id, kind: .known(.endpoint)) }

  static func alert(_ fingerprint: String, name: String = "HostDown", severity: String = "critical",
                    state: String = "firing", group: String? = "pulse-hosts", target: TargetRef? = nil,
                    acked: Bool = false, silencedBy: [String] = []) -> ActiveAlert {
    ActiveAlert(ack: acked ? AlertAck(at: "2026-01-01T00:00:00.000Z", by: "ops", note: nil) : nil,
                annotations: [:], fingerprint: fingerprint, group: group, historyRef: nil, inhibitedBy: [],
                labels: ["alertname": name], name: name, receivers: [], severity: severity,
                silencedBy: silencedBy, startsAt: "2026-01-01T00:00:00.000Z", state: OpenEnum(rawValue: state),
                target: target)
  }

  static func rule(_ name: String, family: String, deadman: Bool = false) -> RuleState {
    RuleState(deadman: deadman, family: family, group: "g", health: OpenEnum(rawValue: "ok"), lastError: nil,
              lastEvaluationAt: nil, name: name, state: "inactive")
  }

  static func silence(_ id: String, matchers: [SilenceMatcher] = [], comment: String = "") -> ActiveSilence {
    ActiveSilence(comment: comment, createdBy: "ops", endsAt: "2026-01-02T00:00:00.000Z", id: id, matchers: matchers,
                  startsAt: "2026-01-01T00:00:00.000Z", state: OpenEnum(rawValue: "active"))
  }

  static func payload(alerts: [ActiveAlert] = [], rules: [RuleState] = [],
                      silences: [ActiveSilence] = []) -> AlertsPayload {
    AlertsPayload(alertmanager: availability(), alerts: alerts, generatedAt: "2026-01-01T00:00:00.000Z",
                  rules: rules, silences: silences, vmalert: availability())
  }
}

extension FacetSelection {
  /// A selection from a parity case's compact selection object (`{facetRawValue: [values]}`).
  init(parity json: ParityJSON) throws {
    let raw = try json.decode([String: [String]].self)
    var values: [Facet: Set<String>] = [:]
    for (key, list) in raw {
      let facet = try #require(Facet(rawValue: key), "unknown facet \(key)")
      if !list.isEmpty { values[facet] = Set(list) }
    }
    self.init(values: values)
  }
}
