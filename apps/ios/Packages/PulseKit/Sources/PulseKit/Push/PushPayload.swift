import Foundation

/// The APNs JSON body as the app receives it in a notification's `userInfo`. Unknown members at every level are
/// ignored, and every enumerated field is an `OpenEnum`, so an unknown value never fails decoding. Values are carried
/// raw and untrusted; semantic validation happens in the payload interpreter.
public struct PushPayload: Decodable, Sendable {
  /// Apple-defined keys.
  public let aps: PushAPS
  /// Optional so a payload whose `pulse` member is missing still decodes as far as `aps`.
  public let pulse: PulsePushInfo?
}

/// Apple-defined keys.
public struct PushAPS: Decodable, Sendable {
  /// The visible title and body.
  public let alert: PushAlertText
  /// The notification category.
  public let category: OpenEnum<PushCategory>?
  /// JSON key `interruption-level`.
  public let interruptionLevel: OpenEnum<PushInterruptionLevel>?
  /// Present only when audible (`"default"`).
  public let sound: String?
  /// The firing-alert count. Absent → the badge is left unchanged.
  public let badge: Int?

  enum CodingKeys: String, CodingKey { case alert, category, sound, badge, interruptionLevel = "interruption-level" }
}

/// Visible text. At most `PushLimits.titleBytes` and `PushLimits.bodyBytes` UTF-8 bytes on the wire.
public struct PushAlertText: Decodable, Sendable {
  /// The notification title.
  public let title: String
  /// The notification body.
  public let body: String
}

/// Pulse-defined keys.
public struct PulsePushInfo: Decodable, Sendable {
  /// Payload format version. 1 in contract 1.x. Another value is decoded, not rejected.
  public let v: Int
  /// What the notification is about: an alert, a summary or a test.
  public let kind: OpenEnum<PushKind>
  /// Equal to `apns-collapse-id`; `nil` only for `test`.
  public let collapseId: String?
  /// Where a tap should go.
  public let target: PushTarget
  /// Present iff `kind == alert`.
  public let alert: PushAlertInfo?
  /// Present iff `kind == summary`.
  public let summary: PushSummaryInfo?
}

/// The deep-link target. `fingerprint` is present only when `screen == alert`, and it is untrusted.
public struct PushTarget: Decodable, Sendable {
  /// The screen to open.
  public let screen: OpenEnum<PushTargetScreen>
  /// The alert to open; validate against `PushLimits.fingerprintPattern` before use.
  public let fingerprint: String?
}

/// The single alert a notification is about.
public struct PushAlertInfo: Decodable, Sendable {
  /// 16 lowercase hex characters on the wire; untrusted.
  public let fingerprint: String
  /// Firing or resolved.
  public let status: OpenEnum<PushAlertStatus>
  /// The alert's severity.
  public let severity: OpenEnum<PushSeverity>
  /// The alertname; at most 128 UTF-8 bytes on the wire. Untrusted: validate before use.
  public let name: String?
  /// The server's default silence scope. Untrusted: validate every matcher before use.
  public let scope: [SilenceMatcherInput]?

  private enum CodingKeys: String, CodingKey { case fingerprint, status, severity, name, scope }

  /// `fingerprint`, `status` and `severity` must decode (a failure there fails the payload). `name` and `scope` are
  /// tolerant: a wrong type or a malformed matcher gives nil, never a lost notification.
  public init(from decoder: any Decoder) throws {
    let c = try decoder.container(keyedBy: CodingKeys.self)
    fingerprint = try c.decode(String.self, forKey: .fingerprint)
    status = try c.decode(OpenEnum<PushAlertStatus>.self, forKey: .status)
    severity = try c.decode(OpenEnum<PushSeverity>.self, forKey: .severity)
    name = (try? c.decodeIfPresent(String.self, forKey: .name)) ?? nil
    scope = (try? c.decodeIfPresent([SilenceMatcherInput].self, forKey: .scope)) ?? nil
  }
}

/// The group roll-up of a summary notification.
public struct PushSummaryInfo: Decodable, Sendable {
  /// `g-` + 16 hex characters.
  public let group: String
  /// The number of firing alerts in the group.
  public let firing: Int
  /// The number of resolved alerts in the group.
  public let resolved: Int
  /// `nil` when no firing alert was newly notified.
  public let severity: OpenEnum<PushSeverity>?
}
