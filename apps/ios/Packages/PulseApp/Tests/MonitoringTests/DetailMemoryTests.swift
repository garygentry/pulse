import Foundation
import MonitoringCore
import PulseKit
import Testing
@testable import Monitoring

@MainActor
@Suite("DetailMemory")
struct DetailMemoryTests {
  let base: ActiveAlert

  init() throws {
    let payload = try TestPayloads.payload(.alerts, as: AlertsPayload.self)
    base = try #require(payload.alerts.first)
  }

  /// `base` with a new fingerprint and name.
  func alert(_ fingerprint: String, name: String = "HostDown") -> ActiveAlert {
    ActiveAlert(ack: base.ack, annotations: base.annotations, fingerprint: fingerprint, group: base.group,
                historyRef: base.historyRef, inhibitedBy: base.inhibitedBy, labels: base.labels, name: name,
                receivers: base.receivers, severity: base.severity, silencedBy: base.silencedBy,
                startsAt: base.startsAt, state: base.state, target: base.target)
  }

  /// The typical overview with its hosts replaced by `count` service-less hosts `h-0` … `h-<count-1>`.
  static func overview(hosts count: Int) throws -> OverviewSnapshotV2 {
    var object = try #require(try JSONSerialization.jsonObject(with: TestPayloads.data(.overview)) as? [String: Any])
    var host = try #require((object["hosts"] as? [[String: Any]])?.first)
    host["services"] = []
    object["hosts"] = (0..<count).map { index -> [String: Any] in
      var copy = host
      copy["drilldownId"] = "h-\(index)"
      copy["name"] = "host-\(index)"
      return copy
    }
    return try JSONDecoder().decode(OverviewSnapshotV2.self, from: JSONSerialization.data(withJSONObject: object))
  }

  @Test("An alert absent from a later value is kept")
  func absentAlertKept() {
    let memory = DetailMemory()
    memory.remember(alerts: [alert("a"), alert("b")])
    memory.remember(alerts: [alert("b")])
    #expect(memory.alert("a") == alert("a"))
    #expect(memory.alert("b") == alert("b"))
    #expect(memory.alert("zzz") == nil)
  }

  @Test("Replacing an alert stores the new value")
  func replaceStoresNewValue() {
    let memory = DetailMemory()
    memory.remember(alerts: [alert("a", name: "Old")])
    memory.remember(alerts: [alert("a", name: "New")])
    #expect(memory.alert("a")?.name == "New")
  }

  @Test("1025 alerts evict the oldest")
  func alertEviction() {
    let memory = DetailMemory()
    let alerts = (0..<1025).map { alert("fp-\($0)") }
    memory.remember(alerts: alerts)
    #expect(DetailMemory.maxAlerts == 1024)
    #expect(memory.alert("fp-0") == nil)
    #expect(memory.alert("fp-1") != nil)
    #expect(memory.alert("fp-1024") != nil)
  }

  @Test("Eviction across calls removes the oldest remembered first")
  func alertEvictionAcrossCalls() {
    let memory = DetailMemory()
    memory.remember(alerts: (0..<1024).map { alert("fp-\($0)") })
    memory.remember(alerts: [alert("new")])
    #expect(memory.alert("fp-0") == nil)
    #expect(memory.alert("fp-1") != nil)
    #expect(memory.alert("new") != nil)
  }

  @Test("Replacing an alert moves it to newest")
  func replaceMovesToNewest() {
    let memory = DetailMemory()
    memory.remember(alerts: (0..<1024).map { alert("fp-\($0)") })
    memory.remember(alerts: [alert("fp-0")])
    memory.remember(alerts: [alert("new")])
    #expect(memory.alert("fp-0") != nil)
    #expect(memory.alert("fp-1") == nil)
    #expect(memory.alert("fp-2") != nil)
  }

  @Test("Typical overview and estate facts are captured for every key")
  func capturesTargets() throws {
    let overview = try TestPayloads.payload(.overview, as: OverviewSnapshotV2.self)
    let estate = try TestPayloads.payload(.estate, as: EstatePayload.self)
    let memory = DetailMemory()
    memory.remember(overview: overview, estate: estate)
    let keys = TargetFacts.allKeys(overview: overview, estate: estate)
    #expect(!keys.isEmpty)
    for key in keys {
      #expect(memory.target(key) == TargetFacts.capture(key, overview: overview, estate: estate))
    }
  }

  @Test("401 targets evict the oldest")
  func targetEviction() throws {
    let memory = DetailMemory()
    memory.remember(overview: try Self.overview(hosts: 401), estate: nil)
    #expect(DetailMemory.maxTargets == 400)
    #expect(memory.target(TargetKey(kind: .host, id: "h-0")) == nil)
    #expect(memory.target(TargetKey(kind: .host, id: "h-1"))?.name == "host-1")
    #expect(memory.target(TargetKey(kind: .host, id: "h-400"))?.name == "host-400")
  }

  @Test("A target absent from a later value is kept")
  func absentTargetKept() throws {
    let memory = DetailMemory()
    memory.remember(overview: try Self.overview(hosts: 2), estate: nil)
    memory.remember(overview: try Self.overview(hosts: 0), estate: nil)
    #expect(memory.target(TargetKey(kind: .host, id: "h-1"))?.name == "host-1")
  }

  @Test("nil arguments contribute nothing")
  func nilContributesNothing() throws {
    let memory = DetailMemory()
    memory.remember(overview: nil, estate: nil)
    #expect(memory.target(TargetKey(kind: .host, id: "h-0")) == nil)

    let overview = try Self.overview(hosts: 1)
    memory.remember(overview: overview, estate: nil)
    let remembered = memory.target(TargetKey(kind: .host, id: "h-0"))
    #expect(remembered?.overviewHost != nil)
    #expect(remembered?.estateHost == nil)
    memory.remember(overview: nil, estate: nil)
    #expect(memory.target(TargetKey(kind: .host, id: "h-0")) == remembered)
    memory.remember(alerts: [])
    #expect(memory.alert("a") == nil)
  }
}
