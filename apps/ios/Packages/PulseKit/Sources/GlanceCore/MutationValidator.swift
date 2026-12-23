import Foundation
import PulseKit

/// Client-side validation of operator writes, the single Swift implementation of the server's mutation rules
/// (`handlers/silences.ts`, `handlers/acks.ts`). Every bound comes from `MutationLimits`.
public enum MutationValidator {
  /// Each rule names one server bound; used for copy. Declaration order is the order `validate` reports in.
  public enum Rule: Sendable, Equatable, Hashable {
    case fingerprint, silenceID
    case noteTooLong, noteControlCharacters
    case rationaleTooShort, rationaleTooLong, rationaleTooManyBytes, rationaleControlCharacters
    case matchersCount, matcherName, matcherValue, alertnameRequired, alertnameMismatch, duplicateMatcher
    case endsAtNotFuture, endsAtTooFar
  }

  /// Every failing rule for `write`, de-duplicated, in `Rule` declaration order, so `first` is a stable message.
  /// Empty means valid. Text is checked trimmed, as `normalized(_:)` sends it.
  public static func validate(_ write: AlertWrite, fingerprint: String, alertName: String?, now: Date) -> [Rule] {
    var found: Set<Rule> = []
    if !isValidID(fingerprint) { found.insert(.fingerprint) }
    switch write {
    case .ack(let note):
      if let note { found.formUnion(noteRules(note)) }
    case .removeAck:
      break
    case .silence(let matchers, let endsAt, let rationale):
      found.formUnion(matcherRules(matchers, alertName: alertName))
      found.formUnion(windowRules(endsAt: endsAt, now: now))
      found.formUnion(rationaleRules(rationale, required: true))
    case .expireSilence(let id, let reason):
      if !isValidID(id) { found.insert(.silenceID) }
      if let reason { found.formUnion(rationaleRules(reason, required: false)) }
    }
    return Rule.allCases.filter(found.contains)
  }

  /// Trim, then check a rationale. `required` is false for expire, where an empty text is absent and valid.
  public static func rationaleRules(_ text: String, required: Bool) -> [Rule] {
    let t = trimmed(text)
    let n = codePoints(t)
    if !required && n == 0 { return [] }
    var rules: [Rule] = []
    if required && n < MutationLimits.rationaleMinChars { rules.append(.rationaleTooShort) }
    if n > MutationLimits.rationaleMaxChars { rules.append(.rationaleTooLong) }
    if (MutationLimits.silenceCommentPrefix + t).utf8.count > MutationLimits.silenceCommentMaxBytes {
      rules.append(.rationaleTooManyBytes)
    }
    if hasForbiddenControl(t, allowNewline: true) { rules.append(.rationaleControlCharacters) }
    return rules
  }

  /// The ack note rules, on the trimmed note.
  static func noteRules(_ note: String) -> [Rule] {
    let t = trimmed(note)
    var rules: [Rule] = []
    if codePoints(t) > MutationLimits.noteMaxChars { rules.append(.noteTooLong) }
    if hasForbiddenControl(t, allowNewline: true) { rules.append(.noteControlCharacters) }
    return rules
  }

  /// The silence matcher rules (`createSilenceBodySchema`), plus the client-only alertname match when `alertName`
  /// is given. Names compare by Unicode scalars, never by Swift `==`.
  static func matcherRules(_ matchers: [SilenceMatcherInput], alertName: String?) -> [Rule] {
    var rules: [Rule] = []
    if matchers.count < MutationLimits.matchersMin || matchers.count > MutationLimits.matchersMax {
      rules.append(.matchersCount)
    }
    if matchers.contains(where: { !isValidLabelName($0.name) }) { rules.append(.matcherName) }
    if matchers.contains(where: { $0.value.utf8.isEmpty || $0.value.utf8.count > MutationLimits.matcherValueMaxBytes }) {
      rules.append(.matcherValue)
    }
    var seen: Set<[Unicode.Scalar]> = []
    if matchers.contains(where: { !seen.insert(Array($0.name.unicodeScalars)).inserted }) {
      rules.append(.duplicateMatcher)
    }
    let alertnames = matchers.filter { scalarsEqual($0.name, alertnameLabel) }
    if alertnames.isEmpty {
      rules.append(.alertnameRequired)
    } else if let alertName, alertnames.contains(where: { !scalarsEqual($0.value, alertName) }) {
      rules.append(.alertnameMismatch)
    }
    return rules
  }

  /// The silence window (`checkSilenceWindow`): both instants floored to whole milliseconds, then
  /// `now < end <= now + MutationLimits.silenceMaxDuration`.
  static func windowRules(endsAt: Date, now: Date) -> [Rule] {
    let endMs = epochMilliseconds(endsAt)
    let nowMs = epochMilliseconds(now)
    let (seconds, attoseconds) = MutationLimits.silenceMaxDuration.components
    let maxMs = seconds * 1000 + attoseconds / 1_000_000_000_000_000
    if endMs <= nowMs { return [.endsAtNotFuture] }
    if endMs > nowMs + maxMs { return [.endsAtTooFar] }
    return []
  }

  /// The label every silence must carry.
  static let alertnameLabel = "alertname"

  static func epochMilliseconds(_ date: Date) -> Int64 {
    Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
  }
}

extension MutationValidator.Rule: CaseIterable {}

// MARK: - Primitives

extension MutationValidator {
  /// JavaScript `String.prototype.trim`: strips leading/trailing U+0009, U+000A, U+000B, U+000C, U+000D, U+0020,
  /// U+00A0, U+1680, U+2000–U+200A, U+2028, U+2029, U+202F, U+205F, U+3000, U+FEFF. U+0085 is not stripped.
  public static func trimmed(_ text: String) -> String {
    let scalars = text.unicodeScalars
    guard let start = scalars.firstIndex(where: { !isJSTrimmable($0) }),
          let last = scalars.lastIndex(where: { !isJSTrimmable($0) })
    else { return "" }
    return String(scalars[start...last])
  }

  static func isJSTrimmable(_ s: Unicode.Scalar) -> Bool {
    switch s.value {
    case 0x09...0x0D, 0x20, 0xA0, 0x1680, 0x2000...0x200A, 0x2028, 0x2029, 0x202F, 0x205F, 0x3000, 0xFEFF: true
    default: false
    }
  }

  /// Server `hasForbiddenControl`: any scalar in U+0000–U+001F, U+007F or U+0080–U+009F; U+000A exempt when
  /// `allowNewline`. `\r` and `\t` are never exempt.
  static func hasForbiddenControl(_ text: String, allowNewline: Bool) -> Bool {
    text.unicodeScalars.contains { s in
      if allowNewline && s.value == 0x0A { return false }
      return s.value <= 0x1F || s.value == 0x7F || (0x80...0x9F).contains(s.value)
    }
  }

  /// Code points: `text.unicodeScalars.count` (equals the JavaScript `for…of` count).
  static func codePoints(_ text: String) -> Int { text.unicodeScalars.count }

  /// Fingerprint or silence id: 1…`MutationLimits.idMaxBytes` UTF-8 bytes, no control character (newline included).
  public static func isValidID(_ value: String) -> Bool {
    let n = value.utf8.count
    return n >= 1 && n <= MutationLimits.idMaxBytes && !hasForbiddenControl(value, allowNewline: false)
  }

  /// `^[A-Za-z_][A-Za-z0-9_]*$` checked byte by byte (any non-ASCII byte fails), and at most
  /// `MutationLimits.matcherNameMaxBytes` bytes.
  static func isValidLabelName(_ name: String) -> Bool {
    let bytes = name.utf8
    guard let first = bytes.first, bytes.count <= MutationLimits.matcherNameMaxBytes else { return false }
    func isLetterOrUnderscore(_ b: UInt8) -> Bool {
      (UInt8(ascii: "A")...UInt8(ascii: "Z")).contains(b) || (UInt8(ascii: "a")...UInt8(ascii: "z")).contains(b)
        || b == UInt8(ascii: "_")
    }
    guard isLetterOrUnderscore(first) else { return false }
    return bytes.dropFirst().allSatisfy { isLetterOrUnderscore($0) || (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0) }
  }

  /// Element-wise `unicodeScalars` equality (no canonical equivalence, unlike Swift `==`).
  static func scalarsEqual(_ a: String, _ b: String) -> Bool { a.unicodeScalars.elementsEqual(b.unicodeScalars) }
}

// MARK: - Normalisation

extension MutationValidator {
  /// The write as it is sent: note, rationale and reason trimmed; an empty note or expire reason becomes nil (the
  /// server treats "" as absent too). Matchers and ids are unchanged (the server never trims them).
  public static func normalized(_ write: AlertWrite) -> AlertWrite {
    switch write {
    case .ack(let note):
      return .ack(note: note.map(trimmed).flatMap { $0.isEmpty ? nil : $0 })
    case .removeAck:
      return .removeAck
    case .silence(let matchers, let endsAt, let rationale):
      return .silence(matchers: matchers, endsAt: endsAt, rationale: trimmed(rationale))
    case .expireSilence(let id, let reason):
      return .expireSilence(id: id, reason: reason.map(trimmed).flatMap { $0.isEmpty ? nil : $0 })
    }
  }
}

// MARK: - Untrusted push scope

/// Validates the untrusted `pulse.alert` members a notification action uses.
public enum PushActionScope {
  /// Which part failed.
  public enum Field: String, Sendable, Equatable { case fingerprint, name, scope }

  /// What a notification's payload allows its actions to send.
  public enum Result: Sendable, Equatable {
    /// Acknowledge and silence may be sent with this scope.
    case silenceable(fingerprint: String, alertName: String, matchers: [SilenceMatcherInput])
    /// No scope in the payload: Acknowledge only; Silence asks the user to open the alert.
    case ackOnly(fingerprint: String)
    /// A present value is invalid: send nothing.
    case invalid(Field)
  }

  /// The server's bound on `pulse.alert.name` (push payload builder), in UTF-8 bytes. Not a contract limit.
  static let nameMaxBytes = 128

  /// Parameters are the payload's `fingerprint`, `name` and `scope`, all untrusted.
  public static func validate(fingerprint: String?, name: String?, scope: [SilenceMatcherInput]?) -> Result {
    guard let fingerprint, PushLimits.isFingerprint(fingerprint) else { return .invalid(.fingerprint) }
    if let name {
      let bytes = name.utf8.count
      if bytes == 0 || bytes > nameMaxBytes || MutationValidator.hasForbiddenControl(name, allowNewline: false) {
        return .invalid(.name)
      }
    }
    guard let scope else { return .ackOnly(fingerprint: fingerprint) }
    guard let name else { return .invalid(.name) }
    if !MutationValidator.matcherRules(scope, alertName: name).isEmpty { return .invalid(.scope) }
    return .silenceable(fingerprint: fingerprint, alertName: name, matchers: scope)
  }
}
