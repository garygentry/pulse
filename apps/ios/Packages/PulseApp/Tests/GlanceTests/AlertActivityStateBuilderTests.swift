import Foundation
import PulseKit
import Testing
@testable import Glance

/// The first local Live Activity content: status precedence, `silencedUntil` and the fallback.
@Suite struct AlertActivityStateBuilderTests {
  static func alert(state: AlertState = .firing, silencedBy: [String] = [], ackBy: String? = nil,
                    unknownState: String? = nil) -> ActiveAlert {
    ActiveAlert(ack: ackBy.map { AlertAck(at: "2026-01-01T00:05:00.000Z", by: $0, note: nil) }, annotations: [:],
                fingerprint: "0000000000000001", group: nil, historyRef: nil, inhibitedBy: [],
                labels: ["alertname": "ExampleHostDown"], name: "ExampleHostDown", receivers: [],
                severity: "critical", silencedBy: silencedBy, startsAt: "2026-01-01T00:00:00.000Z",
                state: unknownState.map { .unknown($0) } ?? .known(state),
                target: TargetRef(id: "host-1.example.com", kind: .known(.host)))
  }

  static func silence(_ id: String, endsAt: String, state: SilenceState = .active) -> ActiveSilence {
    ActiveSilence(comment: "[pulse] maintenance", createdBy: "user-0001", endsAt: endsAt, id: id,
                  matchers: [SilenceMatcher(isEqual: true, isRegex: false, name: "alertname",
                                            value: "ExampleHostDown")],
                  startsAt: "2026-01-01T00:00:00.000Z", state: .known(state))
  }

  @Test func firingByDefault() {
    let s = AlertActivityStateBuilder.state(for: Self.alert(), silences: [])
    #expect(s.status == .known(.firing))
    #expect(s.name == "ExampleHostDown")
    #expect(s.severity == "critical")
    #expect(s.target?.id == "host-1.example.com")
    #expect(s.startsAt == "2026-01-01T00:00:00.000Z")
    #expect(s.ackBy == nil && s.ackAt == nil && s.silencedUntil == nil && s.resolvedAt == nil)
  }

  @Test func acknowledgedCopiesAck() {
    let s = AlertActivityStateBuilder.state(for: Self.alert(ackBy: "Example Operator"), silences: [])
    #expect(s.status == .known(.acknowledged))
    #expect(s.ackBy == "Example Operator")
    #expect(s.ackAt == "2026-01-01T00:05:00.000Z")
  }

  @Test func silencedBeatsAcknowledged() {
    let byList = AlertActivityStateBuilder.state(for: Self.alert(silencedBy: ["s1"], ackBy: "Example Operator"),
                                                 silences: [])
    #expect(byList.status == .known(.silenced))
    #expect(byList.ackBy == "Example Operator")
    let byState = AlertActivityStateBuilder.state(for: Self.alert(state: .silenced, ackBy: "Example Operator"),
                                                  silences: [])
    #expect(byState.status == .known(.silenced))
  }

  @Test func inhibitedAndUnknownReadAsFiring() {
    #expect(AlertActivityStateBuilder.state(for: Self.alert(state: .inhibited), silences: []).status
      == .known(.firing))
    #expect(AlertActivityStateBuilder.state(for: Self.alert(unknownState: "future-state"), silences: []).status
      == .known(.firing))
    #expect(AlertActivityStateBuilder.state(for: Self.alert(state: .inhibited, ackBy: "Example Operator"),
                                            silences: []).status == .known(.acknowledged))
  }

  @Test func silencedUntilIsMaxEndsAtOfActiveMatchingSilences() {
    let silences = [
      Self.silence("s1", endsAt: "2026-01-01T01:00:00.000Z"),
      Self.silence("s2", endsAt: "2026-01-01T03:00:00.000Z"),
      Self.silence("s3", endsAt: "2026-01-01T09:00:00.000Z", state: .expired),
      Self.silence("s4", endsAt: "2026-01-01T10:00:00.000Z", state: .pending),
      Self.silence("other", endsAt: "2026-01-02T00:00:00.000Z"),
    ]
    let s = AlertActivityStateBuilder.state(for: Self.alert(silencedBy: ["s1", "s2", "s3", "s4"]),
                                            silences: silences, fallbackSilencedUntil: "2026-01-05T00:00:00.000Z")
    #expect(s.silencedUntil == "2026-01-01T03:00:00.000Z")
  }

  @Test func comparesTimestampsByDateNotText() {
    let silences = [
      Self.silence("s1", endsAt: "2026-01-01T03:00:00.000Z"),
      Self.silence("s2", endsAt: "2026-01-01T02:30:00.000-01:00"),
    ]
    let s = AlertActivityStateBuilder.state(for: Self.alert(silencedBy: ["s1", "s2"]), silences: silences)
    #expect(s.silencedUntil == "2026-01-01T02:30:00.000-01:00")
  }

  @Test func fallbackOnlyWhenSilencedWithoutMatch() {
    let fallback: WireTimestamp = "2026-01-01T04:00:00.000Z"
    let silenced = AlertActivityStateBuilder.state(for: Self.alert(state: .silenced, silencedBy: ["s9"]),
                                                   silences: [], fallbackSilencedUntil: fallback)
    #expect(silenced.silencedUntil == fallback)
    let firing = AlertActivityStateBuilder.state(for: Self.alert(), silences: [], fallbackSilencedUntil: fallback)
    #expect(firing.silencedUntil == nil)
  }

  @Test func resolvedAtIsAlwaysNil() {
    for alert in [Self.alert(), Self.alert(ackBy: "Example Operator"), Self.alert(state: .silenced)] {
      #expect(AlertActivityStateBuilder.state(for: alert, silences: []).resolvedAt == nil)
    }
  }
}
