// `GET /api/alerts`.

/// `GET /api/alerts`.
public struct AlertsPayload: Codable, Sendable, Equatable {
  public let alertmanager: DataAvailability
  public let alerts: [ActiveAlert]
  public let generatedAt: WireTimestamp
  public let rules: [RuleState]
  public let silences: [ActiveSilence]
  public let vmalert: DataAvailability

  public init(alertmanager: DataAvailability, alerts: [ActiveAlert], generatedAt: WireTimestamp, rules: [RuleState], silences: [ActiveSilence], vmalert: DataAvailability) {
    self.alertmanager = alertmanager
    self.alerts = alerts
    self.generatedAt = generatedAt
    self.rules = rules
    self.silences = silences
    self.vmalert = vmalert
  }
}

/// An active alert.
public struct ActiveAlert: Codable, Sendable, Equatable {
  public let ack: AlertAck?
  public let annotations: [String: String]
  public let fingerprint: String
  public let group: String?
  public let historyRef: HistoryRef?
  public let inhibitedBy: [String]
  public let labels: [String: String]
  public let name: String
  public let receivers: [String]
  /// Free string, not an enum. Normalise it before mapping to a tone.
  public let severity: String
  public let silencedBy: [String]
  public let startsAt: WireTimestamp
  public let state: OpenEnum<AlertState>
  public let target: TargetRef?

  public init(ack: AlertAck?, annotations: [String: String], fingerprint: String, group: String?, historyRef: HistoryRef?, inhibitedBy: [String], labels: [String: String], name: String, receivers: [String], severity: String, silencedBy: [String], startsAt: WireTimestamp, state: OpenEnum<AlertState>, target: TargetRef?) {
    self.ack = ack
    self.annotations = annotations
    self.fingerprint = fingerprint
    self.group = group
    self.historyRef = historyRef
    self.inhibitedBy = inhibitedBy
    self.labels = labels
    self.name = name
    self.receivers = receivers
    self.severity = severity
    self.silencedBy = silencedBy
    self.startsAt = startsAt
    self.state = state
    self.target = target
  }
}

/// An acknowledgement.
public struct AlertAck: Codable, Sendable, Equatable {
  public let at: WireTimestamp
  public let by: String
  public let note: String?

  public init(at: WireTimestamp, by: String, note: String?) {
    self.at = at
    self.by = by
    self.note = note
  }
}

/// A link to the alert's history.
public struct HistoryRef: Codable, Sendable, Equatable {
  /// Constant `alerts.firing`; decoded without a value check.
  public let queryId: String
  public let target: TargetRef?

  public init(queryId: String, target: TargetRef?) {
    self.queryId = queryId
    self.target = target
  }
}

/// An alerting rule's state.
public struct RuleState: Codable, Sendable, Equatable {
  public let deadman: Bool
  public let family: String
  public let group: String
  public let health: OpenEnum<RuleHealth>
  public let lastError: String?
  public let lastEvaluationAt: WireTimestamp?
  public let name: String
  /// Free string.
  public let state: String

  public init(deadman: Bool, family: String, group: String, health: OpenEnum<RuleHealth>, lastError: String?, lastEvaluationAt: WireTimestamp?, name: String, state: String) {
    self.deadman = deadman
    self.family = family
    self.group = group
    self.health = health
    self.lastError = lastError
    self.lastEvaluationAt = lastEvaluationAt
    self.name = name
    self.state = state
  }
}

/// A silence.
public struct ActiveSilence: Codable, Sendable, Equatable {
  public let comment: String
  public let createdBy: String
  public let endsAt: WireTimestamp
  public let id: String
  public let matchers: [SilenceMatcher]
  public let startsAt: WireTimestamp
  public let state: OpenEnum<SilenceState>

  public init(comment: String, createdBy: String, endsAt: WireTimestamp, id: String, matchers: [SilenceMatcher], startsAt: WireTimestamp, state: OpenEnum<SilenceState>) {
    self.comment = comment
    self.createdBy = createdBy
    self.endsAt = endsAt
    self.id = id
    self.matchers = matchers
    self.startsAt = startsAt
    self.state = state
  }
}

/// One silence matcher.
public struct SilenceMatcher: Codable, Sendable, Equatable {
  public let isEqual: Bool
  public let isRegex: Bool
  public let name: String
  public let value: String

  public init(isEqual: Bool, isRegex: Bool, name: String, value: String) {
    self.isEqual = isEqual
    self.isRegex = isRegex
    self.name = name
    self.value = value
  }
}
