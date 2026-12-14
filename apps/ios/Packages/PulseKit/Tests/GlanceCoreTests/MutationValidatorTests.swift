import Foundation
import PulseKit
import Testing
@testable import GlanceCore

@Suite struct MutationValidatorTests {
  typealias V = MutationValidator
  static let now = Date(timeIntervalSince1970: 1_700_000_000.25)
  static let fp = "0123456789abcdef"
  static let name = "HighLatency"
  static let scope = [SilenceMatcherInput(name: "alertname", value: name), SilenceMatcherInput(name: "job", value: "api")]
  static let rationale = "Deploying a fix now"
  static let endsAt = now.addingTimeInterval(3600)
  static let weekMs = Int64(MutationLimits.silenceMaxDuration.components.seconds) * 1000

  static func silence(
    _ matchers: [SilenceMatcherInput] = scope, endsAt: Date = endsAt, rationale: String = rationale,
    alertName: String? = name
  ) -> [V.Rule] {
    V.validate(.silence(matchers: matchers, endsAt: endsAt, rationale: rationale), fingerprint: fp, alertName: alertName, now: now)
  }
  static func ack(_ note: String?) -> [V.Rule] { V.validate(.ack(note: note), fingerprint: fp, alertName: name, now: now) }
  static func expire(_ reason: String?) -> [V.Rule] { expire(id: "sil-1", reason) }
  static func expire(id: String, _ reason: String?) -> [V.Rule] {
    V.validate(.expireSilence(id: id, reason: reason), fingerprint: fp, alertName: name, now: now)
  }
  /// `count` copies of `ch`.
  static func text(_ count: Int, _ ch: Character = "a") -> String { String(repeating: ch, count: count) }

  // MARK: Valid writes

  @Test func validWriteOfEachKindHasNoRules() {
    #expect(Self.ack(nil) == [])
    #expect(Self.ack("Looking") == [])
    #expect(V.validate(.removeAck, fingerprint: Self.fp, alertName: nil, now: Self.now) == [])
    #expect(Self.silence() == [])
    #expect(Self.expire(nil) == [])
    #expect(Self.expire("No longer needed") == [])
  }

  // MARK: Ids

  @Test func idBoundaries() {
    #expect(V.isValidID(Self.text(MutationLimits.idMaxBytes)))
    #expect(!V.isValidID(Self.text(MutationLimits.idMaxBytes + 1)))
    #expect(!V.isValidID(""))
    #expect(!V.isValidID("ab\ncd"))
    #expect(V.validate(.removeAck, fingerprint: Self.text(129), alertName: nil, now: Self.now) == [.fingerprint])
    #expect(V.validate(.removeAck, fingerprint: Self.text(128), alertName: nil, now: Self.now) == [])
    #expect(Self.expire(id: Self.text(129), nil) == [.silenceID])
    #expect(Self.expire(id: Self.text(128), nil) == [])
    #expect(Self.expire(id: "", nil) == [.silenceID])
  }

  // MARK: Note

  @Test func noteCodePointBoundary() {
    #expect(Self.ack(Self.text(MutationLimits.noteMaxChars, "é")) == [])
    #expect(Self.ack(Self.text(MutationLimits.noteMaxChars + 1, "é")) == [.noteTooLong])
    // Trimmed before counting.
    #expect(Self.ack("  " + Self.text(280) + "\u{FEFF}") == [])
  }

  @Test func noteControlCharacters() {
    #expect(Self.ack("line one\nline two") == [])
    #expect(Self.ack("tab\there") == [.noteControlCharacters])
    #expect(Self.ack("cr\rhere") == [.noteControlCharacters])
    #expect(Self.ack("nel\u{85}here") == [.noteControlCharacters])
    #expect(Self.ack("del\u{7F}") == [.noteControlCharacters])
  }

  // MARK: Rationale

  @Test func rationaleCodePointBoundaries() {
    #expect(V.rationaleRules(Self.text(9), required: true) == [.rationaleTooShort])
    #expect(V.rationaleRules(Self.text(10), required: true) == [])
    #expect(V.rationaleRules(Self.text(500), required: true) == [])
    #expect(V.rationaleRules(Self.text(501), required: true) == [.rationaleTooLong])
    #expect(V.rationaleRules("   " + Self.text(9) + "   ", required: true) == [.rationaleTooShort])
  }

  @Test func rationaleByteBoundaryWithMultibyteText() {
    // 168 × "€" (3 bytes) = 504 bytes; + "[pulse] " = 512.
    let max = MutationLimits.silenceCommentMaxBytes - MutationLimits.silenceCommentPrefix.utf8.count
    #expect(max == 504)
    let at = Self.text(max / 3, "€")
    #expect(at.utf8.count == 504)
    #expect(V.rationaleRules(at, required: true) == [])
    let over = at + "a"
    #expect(over.utf8.count == 505)
    #expect(V.rationaleRules(over, required: true) == [.rationaleTooManyBytes])
  }

  @Test func rationaleControlCharacters() {
    #expect(V.rationaleRules("first line\nsecond", required: true) == [])
    #expect(V.rationaleRules("has a\ttab inside", required: true) == [.rationaleControlCharacters])
    #expect(V.rationaleRules("has a\rreturn inside", required: true) == [.rationaleControlCharacters])
    #expect(V.rationaleRules("has a\u{85}NEL inside", required: true) == [.rationaleControlCharacters])
  }

  @Test func expireReasonIsOptionalButBounded() {
    #expect(Self.expire("") == [])
    #expect(Self.expire("   ") == [])
    #expect(Self.expire("short") == [])  // no minimum
    #expect(V.rationaleRules("", required: false) == [])
    let over = Self.text(169, "€")  // 169 code points, 507 bytes
    #expect(Self.expire(over) == [.rationaleTooManyBytes])
    #expect(Self.expire(Self.text(501)) == [.rationaleTooLong])
    #expect(Self.expire("tab\there") == [.rationaleControlCharacters])
  }

  // MARK: Trim

  @Test func trimMatchesJavaScript() {
    #expect(V.trimmed("\u{FEFF}\u{A0} x \u{3000}\u{2028}") == "x")
    #expect(V.trimmed("\t\n\u{0B}\u{0C}\r x\u{1680}\u{2000}\u{200A}\u{2029}\u{202F}\u{205F}") == "x")
    #expect(V.trimmed("\u{85}x\u{85}") == "\u{85}x\u{85}")
    #expect(V.trimmed("\u{200B}x") == "\u{200B}x")  // zero-width space is not JS whitespace
    #expect(V.trimmed("   ") == "")
    #expect(V.trimmed("a b") == "a b")
    // U+0085 survives the trim, so it is then rejected as a control character.
    #expect(V.rationaleRules("\u{85}" + Self.text(10), required: true) == [.rationaleControlCharacters])
    #expect(V.rationaleRules("\u{FEFF}" + Self.text(10) + "\u{A0}", required: true) == [])
  }

  // MARK: Matchers

  @Test func matcherCount() {
    #expect(Self.silence([]) == [.matchersCount, .alertnameRequired])
    let max = [SilenceMatcherInput(name: "alertname", value: Self.name)]
      + (1..<MutationLimits.matchersMax).map { SilenceMatcherInput(name: "l\($0)", value: "v") }
    #expect(max.count == 24)
    #expect(Self.silence(max) == [])
    #expect(Self.silence(max + [SilenceMatcherInput(name: "extra", value: "v")]) == [.matchersCount])
  }

  @Test func labelNameGrammar() {
    for ok in ["a", "_", "A_9", "alertname", String(repeating: "a", count: 128)] { #expect(V.isValidLabelName(ok)) }
    for bad in ["", "9a", "a-b", "a b", "é", "aé", "a\u{FF21}", "a\n", String(repeating: "a", count: 129)] {
      #expect(!V.isValidLabelName(bad))
    }
    #expect(Self.silence(Self.scope + [SilenceMatcherInput(name: "zoné", value: "v")]) == [.matcherName])
  }

  @Test func matcherValueBounds() {
    let v = { (value: String) in Self.silence(Self.scope + [SilenceMatcherInput(name: "x", value: value)]) }
    #expect(v("") == [.matcherValue])
    #expect(v(Self.text(256)) == [])
    #expect(v(Self.text(257)) == [.matcherValue])
    #expect(v(Self.text(86, "€")) == [.matcherValue])  // 258 bytes
    #expect(v("tab\tok") == [])  // control characters allowed in values
  }

  @Test func duplicateMatcher() {
    #expect(Self.silence(Self.scope + [SilenceMatcherInput(name: "job", value: "web")]) == [.duplicateMatcher])
  }

  @Test func alertnameRequiredAndMismatch() {
    #expect(Self.silence([SilenceMatcherInput(name: "job", value: "api")]) == [.alertnameRequired])
    #expect(Self.silence([SilenceMatcherInput(name: "Alertname", value: Self.name)]) == [.alertnameRequired])
    #expect(Self.silence([SilenceMatcherInput(name: "alertname", value: "Other")]) == [.alertnameMismatch])
    #expect(Self.silence([SilenceMatcherInput(name: "alertname", value: "Other")], alertName: nil) == [])
    // Canonically equivalent but not scalar-equal: "é" precomposed vs decomposed.
    let composed = "Caf\u{E9}", decomposed = "Cafe\u{301}"
    #expect(composed == decomposed)
    #expect(!V.scalarsEqual(composed, decomposed))
    #expect(Self.silence([SilenceMatcherInput(name: "alertname", value: decomposed)], alertName: composed) == [.alertnameMismatch])
    #expect(Self.silence([SilenceMatcherInput(name: "alertname", value: composed)], alertName: composed) == [])
  }

  // MARK: Window

  @Test func endsAtWindow() {
    let nowMs = V.epochMilliseconds(Self.now)
    func at(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
    #expect(Self.silence(endsAt: at(nowMs)) == [.endsAtNotFuture])
    #expect(Self.silence(endsAt: Self.now) == [.endsAtNotFuture])
    #expect(Self.silence(endsAt: Self.now.addingTimeInterval(-60)) == [.endsAtNotFuture])
    #expect(Self.silence(endsAt: at(nowMs + 1)) == [])
    #expect(Self.silence(endsAt: at(nowMs + Self.weekMs)) == [])
    #expect(Self.silence(endsAt: at(nowMs + Self.weekMs + 1)) == [.endsAtTooFar])
  }

  @Test func endsAtFloorsToMilliseconds() {
    // Sub-millisecond parts are dropped on both instants.
    let now = Date(timeIntervalSince1970: 1_700_000_000.0009)
    let sameMs = Date(timeIntervalSince1970: 1_700_000_000.0004)
    #expect(V.validate(.silence(matchers: Self.scope, endsAt: sameMs.addingTimeInterval(0.0005), rationale: Self.rationale),
                       fingerprint: Self.fp, alertName: Self.name, now: now) == [.endsAtNotFuture])
  }

  // MARK: Order and de-duplication

  @Test func rulesInDeclarationOrderWithoutDuplicates() {
    let matchers = [
      SilenceMatcherInput(name: "9bad", value: ""), SilenceMatcherInput(name: "9bad", value: ""),
      SilenceMatcherInput(name: "alertname", value: "Other"),
    ]
    let rules = V.validate(
      .silence(matchers: matchers, endsAt: Self.now, rationale: "a\tb"), fingerprint: "", alertName: Self.name, now: Self.now)
    #expect(rules == [
      .fingerprint, .rationaleTooShort, .rationaleControlCharacters, .matcherName, .matcherValue, .alertnameMismatch,
      .duplicateMatcher, .endsAtNotFuture,
    ])
    #expect(Set(rules).count == rules.count)
    #expect(V.Rule.allCases.first == .fingerprint && V.Rule.allCases.last == .endsAtTooFar)
    #expect(V.Rule.allCases.count == 16)
  }

  // MARK: Normalisation

  @Test func normalizedTrimsTextOnly() {
    #expect(V.normalized(.ack(note: "  hi\u{FEFF}")) == .ack(note: "hi"))
    #expect(V.normalized(.ack(note: " \u{A0} ")) == .ack(note: nil))
    #expect(V.normalized(.ack(note: nil)) == .ack(note: nil))
    #expect(V.normalized(.removeAck) == .removeAck)
    let m = [SilenceMatcherInput(name: "alertname", value: " padded ")]
    #expect(V.normalized(.silence(matchers: m, endsAt: Self.endsAt, rationale: "  why  "))
      == .silence(matchers: m, endsAt: Self.endsAt, rationale: "why"))
    #expect(V.normalized(.expireSilence(id: " id ", reason: "  ")) == .expireSilence(id: " id ", reason: nil))
    #expect(V.normalized(.expireSilence(id: "id", reason: " done ")) == .expireSilence(id: "id", reason: "done"))
  }

  @Test func writeKind() {
    #expect(AlertWrite.ack(note: nil).kind == .ack)
    #expect(AlertWrite.removeAck.kind == .removeAck)
    #expect(AlertWrite.silence(matchers: [], endsAt: Self.now, rationale: "").kind == .silence)
    #expect(AlertWrite.expireSilence(id: "x", reason: nil).kind == .expireSilence)
  }
}
