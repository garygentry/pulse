import Foundation
import PulseKit
import Testing
@testable import GlanceCore

@Suite struct PushActionScopeTests {
  static let fp = "0123456789abcdef"
  static let name = "HighLatency"
  static let scope = [SilenceMatcherInput(name: "alertname", value: name), SilenceMatcherInput(name: "job", value: "api")]

  @Test(arguments: [nil, "", "0123456789ABCDEF", "0123456789abcde", "0123456789abcdef0", "0123456789abcdeg"])
  func step1InvalidFingerprint(_ fp: String?) {
    #expect(PushActionScope.validate(fingerprint: fp, name: Self.name, scope: Self.scope) == .invalid(.fingerprint))
  }

  @Test(arguments: ["", String(repeating: "a", count: 129), "Bad\nName", "Bad\tName", "Bad\u{85}"])
  func step2InvalidName(_ name: String) {
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: name, scope: nil) == .invalid(.name))
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: name, scope: Self.scope) == .invalid(.name))
  }

  @Test func step2NameAtBoundIsValid() {
    let name = String(repeating: "a", count: 128)
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: name, scope: nil) == .ackOnly(fingerprint: Self.fp))
  }

  @Test func step3NoScopeIsAckOnly() {
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: Self.name, scope: nil) == .ackOnly(fingerprint: Self.fp))
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: nil, scope: nil) == .ackOnly(fingerprint: Self.fp))
  }

  @Test func step4ScopeWithoutName() {
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: nil, scope: Self.scope) == .invalid(.name))
  }

  @Test(arguments: [
    [SilenceMatcherInput](),
    [SilenceMatcherInput(name: "job", value: "api")],
    [SilenceMatcherInput(name: "alertname", value: "Other")],
    [SilenceMatcherInput(name: "alertname", value: "HighLatency"), SilenceMatcherInput(name: "9x", value: "v")],
    [SilenceMatcherInput(name: "alertname", value: "HighLatency"), SilenceMatcherInput(name: "x", value: "")],
    [SilenceMatcherInput(name: "alertname", value: "HighLatency"), SilenceMatcherInput(name: "alertname", value: "HighLatency")],
    [SilenceMatcherInput(name: "alertname", value: "HighLatency")]
      + (0..<MutationLimits.matchersMax).map { SilenceMatcherInput(name: "l\($0)", value: "v") },
  ])
  func step5InvalidScope(_ scope: [SilenceMatcherInput]) {
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: Self.name, scope: scope) == .invalid(.scope))
  }

  @Test func step5ScopeComparedByScalars() {
    let scope = [SilenceMatcherInput(name: "alertname", value: "Cafe\u{301}")]
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: "Caf\u{E9}", scope: scope) == .invalid(.scope))
  }

  @Test func step6Silenceable() {
    #expect(PushActionScope.validate(fingerprint: Self.fp, name: Self.name, scope: Self.scope)
      == .silenceable(fingerprint: Self.fp, alertName: Self.name, matchers: Self.scope))
  }
}
