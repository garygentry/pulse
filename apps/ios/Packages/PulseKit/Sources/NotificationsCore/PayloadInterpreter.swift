import Foundation
import PulseKit

/// What a delivered notification means to the app, after fallbacks and validation. Built by
/// `PayloadInterpreter.interpret(userInfo:deliveredAt:)`. Never persisted.
public struct InterpretedNotification: Sendable, Equatable {
  /// The resolved kind, including the unknown and undecodable fallbacks.
  public let kind: InterpretedKind
  /// Plain text, at most `PushLimits.titleBytes`; `nil` when absent, empty after truncation, or undecodable.
  public let title: String?
  /// Plain text, at most `PushLimits.bodyBytes`; `nil` only when undecodable.
  public let body: String?
  /// Resolved with the contract fallback; `nil` for non-alert kinds.
  public let severity: PushSeverity?
  /// Resolved with the contract fallback; `nil` for non-alert kinds.
  public let status: PushAlertStatus?
  /// Where a tap goes, after fingerprint validation.
  public let destination: TapDestination
  /// `aps.badge`; diagnostics only (the system applied it).
  public let badge: Int?
  /// `UNNotification.date`.
  public let deliveredAt: Date
  /// `pulse.collapseId`, cut to 64 bytes; `nil` for `test` or when undecodable.
  public let collapseId: String?
  /// `pulse.v` when decoded; `nil` when undecodable.
  public let formatVersion: Int?
  /// Which contract fallbacks or defensive rules changed a value.
  public let fallbacks: Set<PayloadFallback>

  /// Memberwise.
  public init(kind: InterpretedKind, title: String?, body: String?, severity: PushSeverity?, status: PushAlertStatus?,
              destination: TapDestination, badge: Int?, deliveredAt: Date, collapseId: String?,
              formatVersion: Int?, fallbacks: Set<PayloadFallback>) {
    self.kind = kind
    self.title = title
    self.body = body
    self.severity = severity
    self.status = status
    self.destination = destination
    self.badge = badge
    self.deliveredAt = deliveredAt
    self.collapseId = collapseId
    self.formatVersion = formatVersion
    self.fallbacks = fallbacks
  }

  /// `undecodable` for `.undecodable`, `fallback` when any fallback applied, else `ok`.
  public var decodeOutcome: PayloadDecodeOutcome {
    if kind == .undecodable { return .undecodable }
    return fallbacks.isEmpty ? .ok : .fallback
  }
}

/// The interpreted kind of a notification.
public enum InterpretedKind: Sendable, Equatable {
  case alert, summary, test
  /// `pulse.kind` was a value this build does not know: show the text, open home.
  case unknownKind
  /// Not decodable even after fallbacks: shown as the system delivered it, tap opens the Overview root.
  case undecodable
}

/// Where a tap should go, before attribution.
public enum TapDestination: Sendable, Equatable {
  /// `alert` with a fingerprint that matched `PushLimits.fingerprintPattern`.
  case alert(fingerprint: String)
  /// `alert` whose fingerprint was missing or invalid. `hasSnapshot` is true when a title is available, so the
  /// payload-only view can be shown instead of home.
  case invalidAlert(hasSnapshot: Bool)
  /// `alerts`: Firing tab, no filters.
  case alerts
  /// `home`, unknown screen, test, unknown kind, undecodable.
  case home
}

/// The content the payload-only view shows. Built from an `InterpretedNotification`; lives only in the sheet's state.
public struct PayloadSnapshot: Sendable, Equatable {
  /// The interpreted title.
  public let title: String
  /// The interpreted body; empty when absent.
  public let body: String
  /// The interpreted severity; `.unknown` when the notification has none.
  public let severity: PushSeverity
  /// The interpreted alert status; `.firing` when the notification has none.
  public let status: PushAlertStatus
  /// `InterpretedNotification.deliveredAt`.
  public let receivedAt: Date
  /// `nil` unless the destination was `.alert`, so a hand-off never routes an invalid fingerprint.
  public let fingerprint: String?

  /// `nil` iff `notification.title == nil` (undecodable, or an empty title). Otherwise the missing pieces fall back the
  /// same way as the wire: body `""`, severity `.unknown`, status `.firing`.
  public init?(_ notification: InterpretedNotification) {
    guard let title = notification.title else { return nil }
    self.title = title
    self.body = notification.body ?? ""
    self.severity = notification.severity ?? .unknown
    self.status = notification.status ?? .firing
    self.receivedAt = notification.deliveredAt
    if case .alert(let fingerprint) = notification.destination {
      self.fingerprint = fingerprint
    } else {
      self.fingerprint = nil
    }
  }
}

/// Which contract fallback or defensive rule changed a value while interpreting a payload. Diagnostics only.
public enum PayloadFallback: String, Sendable, Hashable, CaseIterable {
  /// `pulse.kind` unknown → `InterpretedKind.unknownKind`.
  case kind
  /// `pulse.alert.status` unknown → `.firing`.
  case status
  /// `pulse.alert.severity` unknown → `.unknown`.
  case severity
  /// `pulse.target.screen` unknown → home.
  case targetScreen
  /// `aps.category` unknown → no category.
  case category
  /// `aps.interruption-level` unknown (the system applied its own; recorded only).
  case interruptionLevel
  /// An `alert` target whose fingerprint was missing or failed `PushLimits.fingerprintPattern`.
  case fingerprint
  /// `kind == alert` with no `pulse.alert` member: severity `.unknown`, status `.firing`.
  case missingAlertInfo
  /// Title re-truncated to `PushLimits.titleBytes`.
  case titleTruncated
  /// Body re-truncated to `PushLimits.bodyBytes`.
  case bodyTruncated
  /// `pulse.v != 1`. Decoded anyway.
  case formatVersion
}

/// The `outcome` of interpreting a payload, for diagnostics.
public enum PayloadDecodeOutcome: String, Sendable, Equatable {
  case ok, fallback, undecodable
}

/// Turns a delivered notification's `userInfo` into an `InterpretedNotification`. Pure, total, and never traps.
public enum PayloadInterpreter {
  /// APNs' `apns-collapse-id` limit. A longer value is cut defensively because `collapseId` may be shown in
  /// Diagnostics.
  static let collapseIdBytes = 64

  /// - Parameters:
  ///   - userInfo: `UNNotificationContent.userInfo`, as delivered. Untrusted.
  ///   - deliveredAt: `UNNotification.date`.
  /// - Returns: Never fails. An unusable payload yields `kind == .undecodable` with destination `.home`.
  public static func interpret(userInfo: [AnyHashable: Any], deliveredAt: Date) -> InterpretedNotification {
    guard let payload = decode(userInfo), let pulse = payload.pulse else {
      return undecodable(deliveredAt: deliveredAt)
    }
    return interpret(aps: payload.aps, pulse: pulse, deliveredAt: deliveredAt)
  }

  /// Re-serialises and decodes. `nil` on any failure.
  ///
  /// `JSONSerialization.data(withJSONObject:)` raises an Objective-C exception, which Swift cannot catch, for an object
  /// that is not valid JSON: a non-`String` key, an `NSDate`, `NaN` or infinity. `isValidJSONObject` is therefore
  /// checked first; it rejects all of those, which keeps this function trap-free.
  static func decode(_ userInfo: [AnyHashable: Any]) -> PushPayload? {
    guard JSONSerialization.isValidJSONObject(userInfo),
          let data = try? JSONSerialization.data(withJSONObject: userInfo) else { return nil }
    return try? JSONDecoder().decode(PushPayload.self, from: data)
  }

  /// The `.undecodable` value: no text, no enums, destination `.home` (the Overview root).
  static func undecodable(deliveredAt: Date) -> InterpretedNotification {
    InterpretedNotification(kind: .undecodable, title: nil, body: nil, severity: nil, status: nil,
                            destination: .home, badge: nil, deliveredAt: deliveredAt, collapseId: nil,
                            formatVersion: nil, fallbacks: [])
  }

  /// Applies fallbacks and validation to a decoded payload.
  static func interpret(aps: PushAPS, pulse: PulsePushInfo, deliveredAt: Date) -> InterpretedNotification {
    var fallbacks: Set<PayloadFallback> = []

    let kind: InterpretedKind
    switch pulse.kind {
    case .known(.alert): kind = .alert
    case .known(.summary): kind = .summary
    case .known(.test): kind = .test
    case .unknown: kind = .unknownKind; fallbacks.insert(.kind)
    }

    // Diagnostics-only fields: the system already applied them.
    if aps.category != nil, NotificationCategoryID(aps.category) == nil { fallbacks.insert(.category) }
    if case .unknown? = aps.interruptionLevel { fallbacks.insert(.interruptionLevel) }
    if pulse.v != 1 { fallbacks.insert(.formatVersion) }

    // Text: plain String, re-truncated on Unicode scalar boundaries, never interpreted as markup. No ellipsis is
    // added: the server already adds one, and a second could push the text past the limit.
    let rawTitle = aps.alert.title
    let title = UTF8Text.truncated(rawTitle, maxBytes: PushLimits.titleBytes)
    if title.utf8.count != rawTitle.utf8.count { fallbacks.insert(.titleTruncated) }
    let rawBody = aps.alert.body
    let body = UTF8Text.truncated(rawBody, maxBytes: PushLimits.bodyBytes)
    if body.utf8.count != rawBody.utf8.count { fallbacks.insert(.bodyTruncated) }
    let keptTitle: String? = title.isEmpty ? nil : title

    // Severity and status: alert kind only.
    var severity: PushSeverity?
    var status: PushAlertStatus?
    if kind == .alert {
      if let info = pulse.alert {
        severity = info.severity.resolved
        status = info.status.resolved
        if info.severity.known == nil { fallbacks.insert(.severity) }
        if info.status.known == nil { fallbacks.insert(.status) }
      } else {
        severity = .unknown
        status = .firing
        fallbacks.insert(.missingAlertInfo)
      }
    }

    let destination = Self.destination(kind: kind, pulse: pulse, hasTitle: keptTitle != nil, fallbacks: &fallbacks)
    let collapseId = pulse.collapseId.map { UTF8Text.truncated($0, maxBytes: collapseIdBytes) }

    return InterpretedNotification(kind: kind, title: keptTitle, body: body, severity: severity, status: status,
                                   destination: destination, badge: aps.badge, deliveredAt: deliveredAt,
                                   collapseId: collapseId, formatVersion: pulse.v, fallbacks: fallbacks)
  }

  /// Where a tap goes, before attribution. A summary whose screen says `alert` goes home, because a summary has no
  /// single alert to show. The fingerprint never leaves this function unvalidated.
  static func destination(kind: InterpretedKind, pulse: PulsePushInfo, hasTitle: Bool,
                          fallbacks: inout Set<PayloadFallback>) -> TapDestination {
    let screen = pulse.target.screen
    if screen.known == nil { fallbacks.insert(.targetScreen) }
    switch kind {
    case .test, .unknownKind, .undecodable:
      return .home
    case .summary:
      return screen.resolved == .alerts ? .alerts : .home
    case .alert:
      switch screen.resolved {
      case .home: return .home
      case .alerts: return .alerts
      case .alert:
        if let fingerprint = validFingerprint(pulse.target.fingerprint ?? pulse.alert?.fingerprint) {
          return .alert(fingerprint: fingerprint)
        }
        fallbacks.insert(.fingerprint)
        return .invalidAlert(hasSnapshot: hasTitle)
      }
    }
  }

  /// `raw` when it is exactly 16 lowercase hex characters (`PushLimits.fingerprintPattern`), else `nil`. The byte-count
  /// pre-check rejects trailing-newline and oversized values before the regex runs, and `try?` makes a regex failure
  /// count as invalid.
  static func validFingerprint(_ raw: String?) -> String? {
    guard let raw, raw.utf8.count == 16,
          (try? PushLimits.fingerprintPattern.wholeMatch(in: raw)) != nil else { return nil }
    return raw
  }
}
