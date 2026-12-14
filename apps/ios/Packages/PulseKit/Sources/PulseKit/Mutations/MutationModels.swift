// Wire models of the four phone mutations (contract 1.2). JSON keys equal property names. Optional members are omitted
// when nil, which the server's strict schema accepts.

/// One exact-match silence matcher.
public struct SilenceMatcherInput: Codable, Sendable, Hashable {
  /// The label name; `MutationLimits.labelNamePattern`.
  public let name: String
  /// The label value; at most `MutationLimits.matcherValueMaxBytes` UTF-8 bytes.
  public let value: String

  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

// MARK: - Request bodies (encode-only on the wire; `Codable` for fixtures)

/// `POST /api/mutations/acks`.
public struct SetAckBody: Codable, Sendable, Equatable {
  /// Alert fingerprint; at most `MutationLimits.idMaxBytes`, control-free.
  public let fingerprint: String
  /// Trimmed note, at most `MutationLimits.noteMaxChars` code points; nil sends no note.
  public let note: String?

  public init(fingerprint: String, note: String?) {
    self.fingerprint = fingerprint
    self.note = note
  }
}

/// `POST /api/mutations/acks/remove`.
public struct RemoveAckBody: Codable, Sendable, Equatable {
  /// Fingerprint whose ack is removed.
  public let fingerprint: String

  public init(fingerprint: String) {
    self.fingerprint = fingerprint
  }
}

/// `POST /api/mutations/silences`.
public struct CreateSilenceBody: Codable, Sendable, Equatable {
  /// Source alert fingerprint.
  public let fingerprint: String
  /// `MutationLimits.matchersMin...matchersMax` matchers; `alertname` must be present.
  public let matchers: [SilenceMatcherInput]
  /// ISO-8601 UTC with fractional seconds; in (now, now + `MutationLimits.silenceMaxDuration`].
  public let endsAt: WireTimestamp
  /// Trimmed rationale, `MutationLimits.rationaleMinChars...rationaleMaxChars` code points.
  public let rationale: String

  public init(fingerprint: String, matchers: [SilenceMatcherInput], endsAt: WireTimestamp, rationale: String) {
    self.fingerprint = fingerprint
    self.matchers = matchers
    self.endsAt = endsAt
    self.rationale = rationale
  }
}

/// `POST /api/mutations/silences/expire`.
public struct ExpireSilenceBody: Codable, Sendable, Equatable {
  /// Silence to expire; at most `MutationLimits.idMaxBytes`.
  public let silenceId: String
  /// Optional trimmed rationale (audited only); nil sends none.
  public let rationale: String?

  public init(silenceId: String, rationale: String?) {
    self.silenceId = silenceId
    self.rationale = rationale
  }
}

// MARK: - Results

/// The result of an acknowledge.
public struct SetAckResult: Codable, Sendable, Equatable {
  /// The acknowledged fingerprint.
  public let fingerprint: String
  /// Stored ack time.
  public let at: WireTimestamp

  public init(fingerprint: String, at: WireTimestamp) {
    self.fingerprint = fingerprint
    self.at = at
  }
}

/// The result of removing an acknowledgement.
public struct RemoveAckResult: Codable, Sendable, Equatable {
  /// The fingerprint.
  public let fingerprint: String
  /// Whether an ack existed and was removed (false is still success: the operation is idempotent).
  public let removed: Bool

  public init(fingerprint: String, removed: Bool) {
    self.fingerprint = fingerprint
    self.removed = removed
  }
}

/// The result of creating a silence.
public struct CreateSilenceResult: Codable, Sendable, Equatable {
  /// Alertmanager silence id.
  public let silenceId: String
  /// Effective end time.
  public let endsAt: WireTimestamp

  public init(silenceId: String, endsAt: WireTimestamp) {
    self.silenceId = silenceId
    self.endsAt = endsAt
  }
}

/// The result of expiring a silence.
public struct ExpireSilenceResult: Codable, Sendable, Equatable {
  /// The expired silence id.
  public let silenceId: String

  public init(silenceId: String) {
    self.silenceId = silenceId
  }
}

/// The 2xx body of a mutation: 201 for silence create, 200 otherwise.
public struct MutationSuccess<Result: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
  /// Always `"succeeded"`.
  public let outcome: String
  /// Server request id, also the `X-Request-Id` header.
  public let requestId: String
  /// The operation result.
  public let result: Result

  public init(outcome: String, requestId: String, result: Result) {
    self.outcome = outcome
    self.requestId = requestId
    self.result = result
  }
}
