import AppShell
import PulseKit
import SwiftUI

/// The three per-severity switches. Rendered only with a pairing whose capability is not suspended (hidden, never
/// disabled), so a new pairing always starts at `NotificationPreferences.defaults`.
struct PreferencesRows: View {
  /// The desired preferences (`PairingRecord.preferences`), saved locally at once.
  let preferences: NotificationPreferences
  /// `PairingRecord.isPendingSync`.
  let isPendingSync: Bool
  let onChange: @MainActor (NotificationPreferences) -> Void

  var body: some View {
    Section {
      ForEach(PreferenceSeverity.allCases) { severity in
        Toggle(isOn: binding(severity)) {
          VStack(alignment: .leading, spacing: 4) {
            StatusLabel(StatusTables.alertSeverity(severity.rawValue))
            Text(severity.detail)
              .font(.footnote)
              .foregroundStyle(Tone.supportingText)
              .fixedSize(horizontal: false, vertical: true)
          }
        }
        .accessibilityIdentifier("notifications.pref.\(severity.rawValue)")
      }
      if isPendingSync {
        VStack(alignment: .leading, spacing: 4) {
          StatusLabel(StatusPresentation(tone: .pending, label: NotificationsStrings.prefsPendingLabel,
                                         symbol: "arrow.triangle.2.circlepath"))
          Text(NotificationsStrings.prefsPendingDetail)
            .font(.footnote)
            .foregroundStyle(Tone.supportingText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notifications.pref.pending")
      }
    } header: {
      Text(NotificationsStrings.prefsHeader)
        .foregroundStyle(Tone.supportingText)
        .accessibilityIdentifier("notifications.prefs.header")
    } footer: {
      Text(NotificationsStrings.prefsUnknownNote)
        .foregroundStyle(Tone.supportingText)
        .accessibilityIdentifier("notifications.pref.unknownNote")
    }
  }

  /// The toggle binding for one severity. Calls `onChange` only when the value actually changes.
  func binding(_ severity: PreferenceSeverity) -> Binding<Bool> {
    Binding(
      get: { preferences[keyPath: severity.keyPath] },
      set: { isOn in
        var next = preferences
        next[keyPath: severity.keyPath] = isOn
        guard next != preferences else { return }
        onChange(next)
      })
  }
}

/// The three wire severities a preference covers, in the order the server ranks them.
enum PreferenceSeverity: String, CaseIterable, Identifiable, Sendable {
  case critical, warning, info
  var id: String { rawValue }

  var keyPath: WritableKeyPath<NotificationPreferences, Bool> {
    switch self {
    case .critical: \.critical
    case .warning: \.warning
    case .info: \.info
    }
  }

  /// How each severity is delivered: critical time-sensitive, warning active, info passive.
  var detail: LocalizedStringResource {
    switch self {
    case .critical: NotificationsStrings.prefsCriticalDetail
    case .warning: NotificationsStrings.prefsWarningDetail
    case .info: NotificationsStrings.prefsInfoDetail
    }
  }
}
