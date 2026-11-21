// Shared building blocks used across every view.

/// A reference to a target (`{id, kind}`), used across every view.
public struct TargetRef: Codable, Sendable, Hashable {
  /// The target's drill-down id.
  public let id: String
  /// The target kind; unknown kinds resolve to the generic-target display rule.
  public let kind: OpenEnum<TargetKind>

  public init(id: String, kind: OpenEnum<TargetKind>) {
    self.id = id
    self.kind = kind
  }
}

/// How current a section's source is.
public struct DataAvailability: Codable, Sendable, Equatable {
  /// When the source last produced good data, or `nil` if never.
  public let lastGoodAt: WireTimestamp?
  /// A human-readable reason when not current.
  public let message: String?
  /// Which source this availability describes.
  public let source: OpenEnum<SourceID>
  /// Current, stale, unavailable or not configured.
  public let state: OpenEnum<AvailabilityState>

  public init(lastGoodAt: WireTimestamp?, message: String?, source: OpenEnum<SourceID>, state: OpenEnum<AvailabilityState>) {
    self.lastGoodAt = lastGoodAt
    self.message = message
    self.source = source
    self.state = state
  }
}

/// A value plus its availability. `value` is `nil` when unavailable.
public struct AvailabilitySection<Value: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
  /// Availability of the value's source.
  public let availability: DataAvailability
  /// The value, or `nil` when the source has never produced one.
  public let value: Value?

  public init(availability: DataAvailability, value: Value?) {
    self.availability = availability
    self.value = value
  }
}

/// Where an estate entry was declared.
public struct Provenance: Codable, Sendable, Equatable {
  public let col: Int
  public let file: String
  public let line: Int
  public let path: String

  public init(col: Int, file: String, line: Int, path: String) {
    self.col = col
    self.file = file
    self.line = line
    self.path = path
  }
}

/// `{class, rationale}` suppression marker in the overview (`class` is a free string there).
public struct OverviewSuppression: Codable, Sendable, Equatable {
  public let `class`: String
  public let rationale: String

  public init(`class`: String, rationale: String) {
    self.`class` = `class`
    self.rationale = rationale
  }
}

/// `{class, rationale}` suppression marker in the estate (`class` is an enum there).
public struct EstateSuppression: Codable, Sendable, Equatable {
  public let `class`: OpenEnum<SuppressionClass>
  public let rationale: String

  public init(`class`: OpenEnum<SuppressionClass>, rationale: String) {
    self.`class` = `class`
    self.rationale = rationale
  }
}

/// A credential reference shown by display text only (`{display, kind}`).
public struct CredentialRef: Codable, Sendable, Equatable {
  public let display: String
  public let kind: OpenEnum<CredentialKind>

  public init(display: String, kind: OpenEnum<CredentialKind>) {
    self.display = display
    self.kind = kind
  }
}

/// A Grafana board link (`{boardUid, url}`).
public struct GrafanaLink: Codable, Sendable, Equatable {
  public let boardUid: String
  public let url: String

  public init(boardUid: String, url: String) {
    self.boardUid = boardUid
    self.url = url
  }
}
