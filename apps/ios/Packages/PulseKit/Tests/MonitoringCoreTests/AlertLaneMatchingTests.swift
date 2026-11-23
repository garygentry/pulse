import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("AlertLaneMatching returns every own lane of an alert")
struct AlertLaneMatchingTests {
  typealias B = TimelineBuilders

  static func lane(_ id: String, host: String? = "web01", service: String? = nil, instance: String? = nil,
                   severity: String? = "critical", target: TargetRef?, attribution: String = "matched") -> AlertHistoryLane {
    AlertHistoryLane(alertname: "DiskFull", attribution: OpenEnum(rawValue: attribution), id: id, intervals: [],
                     labels: LaneLabels(alertname: "DiskFull", host: host, instance: instance, service: service,
                                        severity: severity),
                     provenance: "vmalert", severity: .known(.critical), target: target)
  }

  static func key(target: TargetRef?, host: String? = "web01", severity: String = "critical") -> AlertLaneKey {
    AlertLaneKey(alertname: "DiskFull", target: target,
                 labels: LaneLabels(alertname: "DiskFull", host: host, instance: nil, service: nil, severity: severity))
  }

  @Test("The tuple matches including absent labels (nil equals nil)")
  func tuple() {
    let key = Self.key(target: nil)
    #expect(AlertLaneMatching.isOwnLane(Self.lane("a", target: nil), key: key))
    #expect(!AlertLaneMatching.isOwnLane(Self.lane("b", service: "nginx", target: nil), key: key))
    #expect(!AlertLaneMatching.isOwnLane(Self.lane("c", host: nil, target: nil), key: key))
    #expect(!AlertLaneMatching.isOwnLane(Self.lane("d", severity: "warning", target: nil), key: key))
    #expect(AlertLaneMatching.isOwnLane(Self.lane("e", host: nil, target: nil), key: Self.key(target: nil, host: nil)))
  }

  @Test("Targets disambiguate only when both are present")
  func targets() {
    let web = B.ref("host", "host:web01")
    let db = B.ref("host", "host:db01")
    #expect(AlertLaneMatching.isOwnLane(Self.lane("a", target: web), key: Self.key(target: web)))
    #expect(!AlertLaneMatching.isOwnLane(Self.lane("b", target: db), key: Self.key(target: web)))
    #expect(AlertLaneMatching.isOwnLane(Self.lane("c", target: nil), key: Self.key(target: web)))
    #expect(AlertLaneMatching.isOwnLane(Self.lane("d", target: db), key: Self.key(target: nil)))
  }

  @Test("Several matching lanes are all returned in payload order; zero → .none")
  func several() {
    let web = B.ref("host", "host:web01")
    let payload = B.payload([Self.lane("x", target: B.ref("host", "host:db01")), Self.lane("a", target: web),
                             Self.lane("other", severity: "info", target: web), Self.lane("b", target: nil)])
    let match = AlertLaneMatching.lanes(for: Self.key(target: web), in: payload)
    guard case .lanes(let lanes) = match else { Issue.record("expected lanes, got \(match)"); return }
    #expect(lanes.map(\.id) == ["a", "b"])
    let none = AlertLaneMatching.lanes(for: Self.key(target: web, severity: "page"), in: payload)
    #expect(none == .none)
    #expect(AlertLaneMatching.lanes(for: Self.key(target: web), in: B.payload([])) == .none)
  }

  @Test("ordered: own, then matched, then unmatched, stable")
  func ordered() {
    let payload = B.payload([Self.lane("u", host: "x", target: nil, attribution: "unmatched"),
                             Self.lane("m1", host: "y", target: nil), Self.lane("own", target: nil),
                             Self.lane("odd", host: "z", target: nil, attribution: "future"),
                             Self.lane("m2", host: "w", target: nil)])
    let ids = AlertLaneMatching.ordered(payload, for: Self.key(target: nil)).map(\.id)
    #expect(ids == ["own", "m1", "m2", "u", "odd"])
  }
}
