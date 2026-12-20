import Foundation
import GlanceCore
import PulseKit
import StatusUI

/// Whether the Live Activity draws its Acknowledge button. Pure: the widget extension evaluates it at every render
/// from the app-group mirror, so it follows the push server's write hint.
public enum LiveActivityAckGate {
  /// True only when all four hold: the status resolves to `.firing`; the content is not stale; the mirror's push
  /// server is the activity's server; and that server's write hint allows acknowledging. A nil mirror, or a malformed
  /// server in the attributes, gives false.
  public static func isOffered(state: AlertActivityState, isStale: Bool, attributes: AlertActivityAttributes,
                               mirror: GroupMirror?) -> Bool {
    guard state.status.resolved == .firing, !isStale, let mirror, let key = attributes.serverKey,
          mirror.pushServerID == key else { return false }
    return mirror.writeHints[key.description]?.ack == true
  }
}

/// Text and status inputs for every Live Activity view (Lock Screen banner and Dynamic Island).
public struct AlertActivityPresentation: Sendable, Equatable {
  /// The alert name.
  public let name: String
  /// `target?.id`, or nil.
  public let target: String?
  /// The severity badge (`StatusTables.alertSeverity`).
  public let severity: StatusPresentation
  /// The state chip: tone, icon and label for the status.
  public let stateChip: StatusPresentation
  /// The "Not current" chip, shown in addition to `stateChip` while the content is stale; nil otherwise.
  public let staleChip: StatusPresentation?
  /// "Acknowledged by {name}" / "Silenced until {time}" / "Resolved {time}", or nil.
  public let detailLine: LocalizedStringResource?
  /// `startsAt.date`; nil when unparseable (the timer line is then omitted).
  public let firingSince: Date?
  /// The status is resolved.
  public let isResolved: Bool
  /// The content's stale date has passed.
  public let isStale: Bool
  /// The combined VoiceOver label of the banner's text rows.
  public let accessibilityLabel: LocalizedStringResource

  /// The presentation of `state`, with times relative to now.
  public init(state: AlertActivityState, isStale: Bool) {
    self.init(state: state, isStale: isStale, now: Date(), calendar: .current)
  }

  /// Test seam: times formatted relative to `now` in `calendar`.
  init(state: AlertActivityState, isStale: Bool, now: Date, calendar: Calendar) {
    let status = state.status.resolved
    name = state.name
    target = state.target?.id
    severity = StatusTables.alertSeverity(state.severity)
    stateChip = Self.chip(for: status, severity: state.severity)
    staleChip = isStale ? Self.notCurrentChip : nil
    firingSince = state.startsAt.date
    isResolved = status == .resolved
    self.isStale = isStale

    let detail = Self.detail(for: status, state: state, now: now, calendar: calendar)
    detailLine = detail

    var parts = [state.name]
    if let target = state.target?.id { parts.append(target) }
    parts.append(String(localized: severity.label))
    parts.append(String(localized: stateChip.label))
    if let detail { parts.append(String(localized: detail)) }
    if let since = firingSince, !isResolved {
      parts.append(String(localized: GlanceWidgetsStrings.liveActivityFiringSince(
        Self.time(since, now: now, calendar: calendar))))
    }
    if isStale {
      parts.append(String(localized: GlanceWidgetsStrings.liveActivityNotCurrent))
      parts.append(String(localized: GlanceWidgetsStrings.liveActivityNotUpdated))
    }
    accessibilityLabel = GlanceWidgetsStrings.liveActivityAccessibilityLabel(parts.joined(separator: ", "))
  }

  /// The chip shown while stale.
  static var notCurrentChip: StatusPresentation {
    StatusPresentation(tone: .pending, label: GlanceWidgetsStrings.liveActivityNotCurrent,
                       symbol: LucideIcon.clock.sfSymbol)
  }

  /// The state chip table: firing takes the alert-state entry for its severity; acknowledged is info with a check;
  /// silenced takes the suppressed tone with a bell; resolved is ok with a check.
  static func chip(for status: AlertActivityStatus, severity: String) -> StatusPresentation {
    switch status {
    case .firing:
      return StatusTables.alertState(state: .known(.firing), severity: severity)
    case .acknowledged:
      return StatusPresentation(tone: .info, label: GlanceWidgetsStrings.liveActivityChipAcknowledged,
                                symbol: LucideIcon.circleCheck.sfSymbol)
    case .silenced:
      let tone = StatusTables.alertState(state: .known(.silenced), severity: severity).tone
      return StatusPresentation(tone: tone, label: GlanceWidgetsStrings.liveActivityChipSilenced,
                                symbol: LucideIcon.bell.sfSymbol)
    case .resolved:
      return StatusPresentation(tone: .ok, label: GlanceWidgetsStrings.liveActivityChipResolved,
                                symbol: LucideIcon.circleCheck.sfSymbol)
    }
  }

  static func detail(for status: AlertActivityStatus, state: AlertActivityState, now: Date,
                     calendar: Calendar) -> LocalizedStringResource? {
    switch status {
    case .firing:
      return nil
    case .acknowledged:
      return state.ackBy.map(GlanceWidgetsStrings.liveActivityAcknowledgedBy)
    case .silenced:
      return state.silencedUntil?.date.map {
        GlanceWidgetsStrings.liveActivitySilencedUntil(time($0, now: now, calendar: calendar))
      }
    case .resolved:
      return state.resolvedAt?.date.map {
        GlanceWidgetsStrings.liveActivityResolved(time($0, now: now, calendar: calendar))
      }
    }
  }

  /// Short time in the current time zone; the abbreviated date is added when `date` is not on `now`'s day.
  static func time(_ date: Date, now: Date, calendar: Calendar) -> String {
    var style = Date.FormatStyle(date: .omitted, time: .shortened, timeZone: calendar.timeZone)
    if !calendar.isDate(date, inSameDayAs: now) {
      style = Date.FormatStyle(date: .abbreviated, time: .shortened, timeZone: calendar.timeZone)
    }
    return date.formatted(style)
  }
}
