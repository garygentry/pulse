import Foundation
@testable import PulseKit
import PulseMock

/// The assertions for the four `mutations-*` groups and the `scope` parity table. Failures name fixtures and fields,
/// never fixture values.
///
/// Request fixtures are checked against a test-side mirror of the server's body rules, built only from
/// `MutationLimits`: PulseKit gains its own predicates later, and this check must not depend on them.
enum MutationFixtureCheck {
  /// The fixture epoch. Request fixtures that carry an `endsAt` are generated relative to it.
  static let fixtureEpoch = Date(timeIntervalSince1970: 1_767_225_600)  // 2026-01-01T00:00:00Z

  // MARK: Responses

  /// `outcome` is `succeeded` and `requestId` is non-empty.
  static func success(_ entry: FixtureEntry, _ data: Data) throws {
    struct Envelope: Decodable { let outcome: String; let requestId: String }
    let envelope = try JSONDecoder().decode(Envelope.self, from: data)
    guard envelope.outcome == "succeeded" else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "outcome")
    }
    guard !envelope.requestId.isEmpty else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "requestId")
    }
  }

  // MARK: Refusals

  /// A `MutationRefusal` body: an error envelope whose `details.reason` is a `mutation-reason`.
  struct Refusal: Decodable {
    struct Details: Decodable {
      let reason: OpenEnum<MutationRefusalReason>
      let requestId: String?
    }
    let code: OpenEnum<APIErrorCode>
    let message: String
    let details: Details
  }

  /// Decodes as `Refusal`; the code is a contract code; the reason is known (unless the scenario probes an unknown
  /// reason) and, when the scenario names a reason after `refused-`/`failed-`, equals it.
  static func refusal(_ entry: FixtureEntry, _ data: Data) throws {
    guard let refusal = try FixtureDecoderRegistry.expectDecodes(entry, {
      try JSONDecoder().decode(Refusal.self, from: data)
    }) as? Refusal else { return }
    guard refusal.code.known != nil else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "a contract error code", actual: "unknown code")
    }
    guard entry.status != nil else { throw FixtureCheckFailure.missingIndexField(field: "status", entry: entry.description) }
    if entry.scenario.hasPrefix(UnknownEnumProbe.prefix) {
      try UnknownEnumProbe.verify(entry, decoded: refusal)
      return
    }
    guard let reason = refusal.details.reason.known else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "a known reason", actual: "unknown reason")
    }
    let named = ["refused-", "failed-"].lazy.compactMap { p in
      entry.scenario.hasPrefix(p) ? String(entry.scenario.dropFirst(p.count)) : nil
    }.first
    if let named, let expected = MutationRefusalReason(rawValue: named), expected != reason {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: expected.rawValue, actual: reason.rawValue)
    }
  }

  // MARK: Requests

  /// Why a request body fails the server's rules; `nil` when it passes. Names a field, never a value.
  static func violation(_ op: ContractOperation, _ object: [String: Any]) -> String? {
    switch op {
    case .acknowledge:
      guard keys(object, required: ["fingerprint"], optional: ["note"]) else { return "key set" }
      guard isWireID(object["fingerprint"]) else { return "fingerprint" }
      if object["note"] != nil, !isText(object["note"], minChars: 0, maxChars: MutationLimits.noteMaxChars) {
        return "note"
      }
    case .removeAcknowledgement:
      guard keys(object, required: ["fingerprint"]) else { return "key set" }
      guard isWireID(object["fingerprint"]) else { return "fingerprint" }
    case .createSilence:
      guard keys(object, required: ["fingerprint", "matchers", "endsAt", "rationale"]) else { return "key set" }
      guard isWireID(object["fingerprint"]) else { return "fingerprint" }
      guard let matchers = object["matchers"] as? [Any],
            (MutationLimits.matchersMin...MutationLimits.matchersMax).contains(matchers.count) else { return "matchers" }
      var names: [String] = []
      for m in matchers {
        guard let m = m as? [String: Any], keys(m, required: ["name", "value"]),
              let name = m["name"] as? String, let value = m["value"] as? String,
              isLabelName(name), name.utf8.count <= MutationLimits.matcherNameMaxBytes,
              value.utf8.count <= MutationLimits.matcherValueMaxBytes else { return "matchers[]" }
        names.append(name)
      }
      guard names.contains("alertname") else { return "matchers.alertname" }
      guard let endsAt = (object["endsAt"] as? String)?.date,
            endsAt > fixtureEpoch,
            endsAt <= fixtureEpoch.addingTimeInterval(TimeInterval(MutationLimits.silenceMaxDuration.components.seconds))
      else { return "endsAt" }
      guard isRationale(object["rationale"], minChars: MutationLimits.rationaleMinChars) else { return "rationale" }
    case .expireSilence:
      guard keys(object, required: ["silenceId"], optional: ["rationale"]) else { return "key set" }
      guard isWireID(object["silenceId"]) else { return "silenceId" }
      if object["rationale"] != nil, !isRationale(object["rationale"], minChars: 0) { return "rationale" }
    default:
      return "operation"
    }
    return nil
  }

  /// Applies `expect`: an accepted body passes the rules, decodes as the operation's body type and re-encodes to the
  /// fixture; a rejected one fails the rules with `rejection: INVALID_REQUEST`.
  static func request(_ entry: FixtureEntry, _ op: ContractOperation, _ data: Data) throws {
    let object = try PushFixtureCheck.jsonObject(entry, data)
    let violation = violation(op, object)
    switch entry.expect {
    case .accept:
      if let violation {
        throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "a valid body", actual: "invalid \(violation)")
      }
      let encoded: Data
      do {
        encoded = switch op {
        case .acknowledge: try JSONEncoder().encode(JSONDecoder().decode(SetAckBody.self, from: data))
        case .removeAcknowledgement: try JSONEncoder().encode(JSONDecoder().decode(RemoveAckBody.self, from: data))
        case .createSilence: try JSONEncoder().encode(JSONDecoder().decode(CreateSilenceBody.self, from: data))
        default: try JSONEncoder().encode(JSONDecoder().decode(ExpireSilenceBody.self, from: data))
        }
      } catch {
        throw FixtureCheckFailure.decodeFailed(entry: entry.description, reason: FixtureDecoderRegistry.describe(error))
      }
      try equalsFixture(entry, encoded, object)
    case .reject:
      try PushFixtureCheck.requireRejection(entry)
      if violation == nil { throw FixtureCheckFailure.acceptedButShouldReject(entry: entry.description) }
    }
  }

  /// The client's encoding, parsed back, equals the fixture object.
  static func equalsFixture(_ entry: FixtureEntry, _ encoded: Data, _ object: [String: Any]) throws {
    guard let parsed = try? JSONSerialization.jsonObject(with: encoded) as? [String: Any],
          NSDictionary(dictionary: parsed).isEqual(to: object) else {
      throw FixtureCheckFailure.outcomeMismatch(entry: entry.description, expected: "encoding equals the fixture", actual: "encoding differs")
    }
  }

  // MARK: Rules

  /// `MutationLimits.labelNamePattern` (anchored), compiled per use: `Regex` is not `Sendable`.
  static func isLabelName(_ name: String) -> Bool {
    (try? Regex(MutationLimits.labelNamePattern)).map { name.firstMatch(of: $0) != nil } ?? false
  }

  /// Exactly the required keys, plus any of the optional ones.
  static func keys(_ object: [String: Any], required: Set<String>, optional: Set<String> = []) -> Bool {
    let k = Set(object.keys)
    return required.isSubset(of: k) && k.isSubset(of: required.union(optional))
  }

  /// 1…`idMaxBytes` UTF-8 bytes, no control scalar.
  static func isWireID(_ value: Any?) -> Bool {
    guard let s = value as? String else { return false }
    return (1...MutationLimits.idMaxBytes).contains(s.utf8.count)
      && !s.unicodeScalars.contains { $0.properties.generalCategory == .control }
  }

  /// Free text: trimmed code points within bounds, no control scalar except newline.
  static func isText(_ value: Any?, minChars: Int, maxChars: Int) -> Bool {
    guard let s = value as? String else { return false }
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    return (minChars...maxChars).contains(trimmed.unicodeScalars.count)
      && !s.unicodeScalars.contains { $0 != "\n" && $0.properties.generalCategory == .control }
  }

  /// A silence rationale: text within the rationale bounds whose prefixed comment fits `silenceCommentMaxBytes`.
  static func isRationale(_ value: Any?, minChars: Int) -> Bool {
    guard isText(value, minChars: minChars, maxChars: MutationLimits.rationaleMaxChars), let s = value as? String
    else { return false }
    let comment = MutationLimits.silenceCommentPrefix + s.trimmingCharacters(in: .whitespacesAndNewlines)
    return comment.utf8.count <= MutationLimits.silenceCommentMaxBytes
  }
}

/// `default-silence-scope` parity tables. Verified when the file decodes as `{cases: [{name, labels, expected}]}` (`expected`
/// may be null) with at least one uniquely named case; the scope algorithm's own parity test runs these cases against it.
enum ScopeParityCheck {
  struct File: Decodable {
    struct Case: Decodable {
      let name: String
      let labels: [String: String]
      /// `null` when no default scope exists (no usable `alertname`).
      let expected: [SilenceMatcherInput]?
    }
    let cases: [Case]
  }

  static func verify(_ entry: FixtureEntry, _ data: Data) throws {
    guard let file = try FixtureDecoderRegistry.expectDecodes(entry, { try JSONDecoder().decode(File.self, from: data) })
            as? File else { return }
    guard !file.cases.isEmpty else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "cases")
    }
    guard Set(file.cases.map(\.name)).count == file.cases.count else {
      throw FixtureCheckFailure.fixtureFileMismatch(entry: entry.description, field: "cases[].name")
    }
  }
}
