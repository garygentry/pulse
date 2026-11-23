import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("FiringList")
struct FiringListTests {
  typealias B = AlertsBuilders

  @Test("rows returns payload.alerts unchanged, including a DeadMansSwitch row")
  func rowsUnchanged() {
    let alerts = [B.alert("a"), B.alert("hb", name: FiringList.heartbeatAlertName, severity: "none"),
                  B.alert("c", state: "silenced"), B.alert("d", state: "inhibited")]
    let payload = B.payload(alerts: alerts)
    let rows = FiringList.rows(payload)
    #expect(rows == alerts)
    #expect(rows.map(\.fingerprint) == ["a", "hb", "c", "d"])
  }

  @Test("heartbeatNames falls back to DeadMansSwitch without a deadman rule")
  func heartbeatFallback() {
    let payload = B.payload(rules: [B.rule("HostDown", family: "hosts")])
    #expect(FiringList.heartbeatNames(payload) == ["DeadMansSwitch"])
    #expect(FiringList.heartbeatNames(B.payload()) == ["DeadMansSwitch"])
  }

  @Test("heartbeatNames uses the deadman rules' names")
  func heartbeatFromRules() throws {
    let payload = B.payload(rules: [B.rule("PulseDeadman", family: "deadman", deadman: true),
                                    B.rule("HostDown", family: "hosts"),
                                    B.rule("OtherDeadman", family: "deadman", deadman: true)])
    #expect(FiringList.heartbeatNames(payload) == ["PulseDeadman", "OtherDeadman"])
    let typical = try B.fixture("typical")
    #expect(FiringList.heartbeatNames(typical) == ["PulseDeadman"])
  }

  @Test("visibleRows with no selection returns all rows")
  func visibleRowsNone() throws {
    let typical = try B.fixture("typical")
    #expect(FiringList.visibleRows(typical, selection: .none) == typical.alerts)
    #expect(FiringList.visibleRows(B.payload(), selection: .none).isEmpty)
  }

  @Test("visibleRows filters in server order")
  func visibleRowsFilter() {
    let payload = B.payload(alerts: [B.alert("a"), B.alert("b", severity: "warning"), B.alert("c")])
    let rows = FiringList.visibleRows(payload, selection: FacetSelection(values: [.severity: ["critical"]]))
    #expect(rows.map(\.fingerprint) == ["a", "c"])
  }

  @Test("mayBeIncomplete is true at exactly 1024 alerts")
  func incomplete() throws {
    let at = B.payload(alerts: (0..<1024).map { B.alert(String($0)) })
    let below = B.payload(alerts: (0..<1023).map { B.alert(String($0)) })
    #expect(FiringList.mayBeIncomplete(at))
    #expect(!FiringList.mayBeIncomplete(below))
    #expect(FiringList.mayBeIncomplete(try B.fixture("max-size")))
  }
}
