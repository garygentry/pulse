import AppShell
import MonitoringCore
import PulseKit
import SwiftUI

/// One firing-tab row: severity, name, target, age, summary, receivers, delivery state and the "Acked" marker.
/// Silenced and inhibited alerts are marked, never hidden. Nothing is clamped.
struct FiringRow: View {
  let alert: ActiveAlert

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        StatusLabel(StatusTables.alertSeverity(alert.severity))
        Self.nameText(alert).font(.body.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
        AgeText(startsAt: alert.startsAt).font(.subheadline).foregroundStyle(Tone.supportingText)
      }
      Self.targetText(alert).font(.subheadline).foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
      Text(verbatim: AlertRows.summaryText(alert)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
      AdaptiveStack(verticalAlignment: .center, spacing: 8) {
        StatusLabel(StatusTables.alertState(state: alert.state, severity: alert.severity))
        if let word = Self.stateWord(alert.state) {
          Text(word).font(.caption).foregroundStyle(Tone.supportingText)
        }
        if alert.ack != nil {
          Text(MonitoringStrings.acked)
            .font(.caption)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .overlay(Capsule().strokeBorder(Tone.supportingText))
        }
      }
      Self.receiversText(alert).font(.footnote).foregroundStyle(Tone.supportingText)
        .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 4)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text(verbatim: Self.accessibilityLabel(alert, now: Date.now)))
    .accessibilityValue(Text(verbatim: AlertRows.summaryText(alert)))
    .accessibilityAddTraits(.isButton)
  }

  /// The alert name, or "Unnamed alert" when it is empty.
  static func nameText(_ alert: ActiveAlert) -> Text {
    alert.name.isEmpty ? Text(MonitoringStrings.unnamedAlert) : Text(verbatim: alert.name)
  }

  /// The target in the web's form (`endpoint:` prefix for endpoints), or "No target".
  static func targetText(_ alert: ActiveAlert) -> Text {
    AlertFacets.hostServiceValue(alert.target).map { Text(verbatim: $0) } ?? Text(MonitoringStrings.noTarget)
  }

  /// The receivers joined by ", ", or "No receivers matched".
  static func receiversText(_ alert: ActiveAlert) -> Text {
    alert.receivers.isEmpty ? Text(MonitoringStrings.noReceivers)
      : Text(verbatim: alert.receivers.joined(separator: ", "))
  }

  /// The raw delivery state word shown beside the suppressed label; `nil` for a firing (or unknown) state.
  static func stateWord(_ state: OpenEnum<AlertState>) -> LocalizedStringResource? {
    switch state.known {
    case .silenced: MonitoringStrings.stateSilenced
    case .inhibited: MonitoringStrings.stateInhibited
    case .firing, nil: nil
    }
  }

  /// "<name>, <severity>, <state>[ <word>][, Acked], <target>, started <age>".
  static func accessibilityLabel(_ alert: ActiveAlert, now: Date) -> String {
    var state = String(localized: StatusTables.alertState(state: alert.state, severity: alert.severity).label)
    if let word = stateWord(alert.state) { state += " " + String(localized: word) }
    var parts = [alert.name.isEmpty ? String(localized: MonitoringStrings.unnamedAlert) : alert.name, String(localized: StatusTables.alertSeverity(alert.severity).label), state]
    if alert.ack != nil { parts.append(String(localized: MonitoringStrings.acked)) }
    parts.append(AlertFacets.hostServiceValue(alert.target) ?? String(localized: MonitoringStrings.noTarget))
    parts.append(String(localized: MonitoringStrings.ageA11y(AgeText.spokenAge(startsAt: alert.startsAt, now: now))))
    return parts.joined(separator: ", ")
  }
}
