import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("RelatedAlerts")
struct RelatedAlertsTests {
  typealias B = AlertsBuilders

  @Test("A nil target has no related alerts")
  func nilTarget() {
    let alerts = [B.alert("1"), B.alert("2")]
    #expect(RelatedAlerts.related(to: alerts[0], in: alerts).isEmpty)
    #expect(RelatedAlerts.sameTarget(nil, in: alerts).isEmpty)
  }

  @Test("The alert itself is excluded; sameTarget includes it")
  func excludesSelf() {
    let alerts = [B.alert("1", target: B.host("host:web01")), B.alert("2", target: B.host("host:web01"))]
    #expect(RelatedAlerts.related(to: alerts[0], in: alerts).map(\.fingerprint) == ["2"])
    #expect(RelatedAlerts.sameTarget(B.host("host:web01"), in: alerts).map(\.fingerprint) == ["1", "2"])
  }

  @Test("The same id with a different kind is not related")
  func differentKind() {
    let alerts = [B.alert("1", target: B.host("web01")), B.alert("2", target: B.service("web01")),
                  B.alert("3", target: B.endpoint("web01"))]
    #expect(RelatedAlerts.related(to: alerts[0], in: alerts).isEmpty)
  }

  @Test("Server order is kept")
  func serverOrder() {
    let target = B.service("svc:web01/api")
    let alerts = [B.alert("z", target: target), B.alert("me", target: target), B.alert("x", target: B.host("h")),
                  B.alert("a", target: target)]
    #expect(RelatedAlerts.related(to: alerts[1], in: alerts).map(\.fingerprint) == ["z", "a"])
  }
}
