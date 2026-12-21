// The Live Activity content state (contract 1.2). ActivityKit decodes it from `aps["content-state"]`.

/// `alert-activity-status`. Open; an unknown value is treated as `.firing`.
public enum AlertActivityStatus: String, ContractFallback {
  case firing, acknowledged, silenced, resolved
  public static let contractFallback: Self = .firing
}

/// The state of one followed alert. Used as ActivityKit `ContentState`, which requires `Codable` and `Hashable`.
/// JSON keys equal property names; `null` decodes as nil.
public struct AlertActivityState: Codable, Sendable, Hashable {
  /// Open status; unknown resolves to `.firing`.
  public var status: OpenEnum<AlertActivityStatus>
  /// The alertname.
  public var name: String
  /// The severity label, as sent (open text).
  public var severity: String
  /// The alert's target; nil when it has none.
  public var target: TargetRef?
  /// When the alert started firing.
  public var startsAt: WireTimestamp
  /// Display name of whoever acknowledged; nil when there is no ack.
  public var ackBy: String?
  /// Ack time; nil when there is no ack.
  public var ackAt: WireTimestamp?
  /// Latest end of the active silences on the alert; nil when none.
  public var silencedUntil: WireTimestamp?
  /// When the alert resolved; nil unless `status` is `.resolved`.
  public var resolvedAt: WireTimestamp?

  public init(status: OpenEnum<AlertActivityStatus>, name: String, severity: String, target: TargetRef?,
              startsAt: WireTimestamp, ackBy: String?, ackAt: WireTimestamp?, silencedUntil: WireTimestamp?,
              resolvedAt: WireTimestamp?) {
    self.status = status
    self.name = name
    self.severity = severity
    self.target = target
    self.startsAt = startsAt
    self.ackBy = ackBy
    self.ackAt = ackAt
    self.silencedUntil = silencedUntil
    self.resolvedAt = resolvedAt
  }
}

/// A Live Activity push's `aps.event`. There is no fallback member: an unknown event is ignored (ActivityKit applies
/// that rule), so decoding an unknown raw value fails.
public enum AlertActivityEvent: String, Codable, Sendable, Hashable, CaseIterable {
  /// Replaces the activity's content.
  case update
  /// Ends the activity with final content.
  case end
}

/// Mirrors `CONTRACT_LIMITS.liveActivity`.
public enum LiveActivityLimits {
  /// Max serialised Live Activity push body, in bytes.
  public static let payloadBytes = 4096
  /// Max concurrent follows per device.
  public static let maxFollowsPerDevice = 3
  /// Server-side activity lifetime from `startedAt` (8 h).
  public static let maxLifetime: Duration = .seconds(28_800)
  /// Fewest activity-token characters (hex).
  public static let tokenMinChars = 64
  /// Most activity-token characters (hex).
  public static let tokenMaxChars = 200
}

extension LiveActivityLimits {
  /// Lowercase hex, `tokenMinChars`…`tokenMaxChars` (64…200) characters: the server's follow schema
  /// (`APNS_TOKEN_PATTERN`).
  public static var activityTokenRegex: Regex<Substring> { #/^[0-9a-f]{64,200}$/# }

  /// Whole-string match of `activityTokenRegex`.
  public static func isActivityToken(_ s: String) -> Bool { s.wholeMatch(of: activityTokenRegex) != nil }
}
