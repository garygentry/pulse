import Foundation
import PulseKit
import Testing
@testable import MonitoringCore

@Suite("EffectiveStatus")
struct EffectiveStatusTests {
  static func evidence(_ status: String, _ state: String) -> TargetStatusEvidence {
    TargetStatusEvidence(
      availability: DataAvailability(lastGoodAt: nil, message: nil, source: .known(.renderedEstate),
                                     state: OpenEnum(rawValue: state)),
      status: OpenEnum(rawValue: status))
  }

  @Test("Suppressed stays suppressed even when stale") func suppressed() {
    #expect(EffectiveStatus.of(Self.evidence("suppressed", "stale")) == .suppressed)
    #expect(EffectiveStatus.of(Self.evidence("suppressed", "lost")) == .suppressed)
  }

  @Test("Non-current evidence is unknown", arguments: ["stale", "unavailable", "not-configured", "lost"])
  func notCurrent(_ state: String) {
    #expect(EffectiveStatus.of(Self.evidence("ok", state)) == .unknown)
    #expect(EffectiveStatus.of(Self.evidence("critical", state)) == .unknown)
  }

  @Test("An unknown raw status with current evidence is unknown") func unknownStatus() {
    #expect(EffectiveStatus.of(Self.evidence("degraded", "current")) == .unknown)
  }

  @Test("Current evidence keeps its status") func current() {
    #expect(EffectiveStatus.of(Self.evidence("ok", "current")) == .ok)
    #expect(EffectiveStatus.of(Self.evidence("critical", "current")) == .critical)
    #expect(EffectiveStatus.of(Self.evidence("unknown", "current")) == .unknown)
  }

  @Test("Estate rule: only stale ok becomes unknown") func estate() {
    #expect(EffectiveStatus.estate(base: .ok, stale: true) == .unknown)
    #expect(EffectiveStatus.estate(base: .critical, stale: true) == .critical)
    #expect(EffectiveStatus.estate(base: .warning, stale: true) == .warning)
    #expect(EffectiveStatus.estate(base: .suppressed, stale: true) == .suppressed)
    #expect(EffectiveStatus.estate(base: .ok, stale: false) == .ok)
  }
}
