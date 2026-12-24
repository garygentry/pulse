import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import SwiftUI

/// The Settings › Notifications content. Renders up to three `List` sections: status, per-severity preferences and
/// warnings. Renders nothing when no saved server advertises `push` and push is off with nothing to report, so
/// Settings looks exactly as it does without the feature.
struct NotificationsSettingsSection: View {
  let coordinator: NotificationsCoordinator
  @Environment(ConnectionStore.self) private var store
  @State private var confirmingTurnOff = false

  var body: some View {
    if Self.isVisible(hasPairing: coordinator.pairingRecord != nil,
                      removedNoticePending: coordinator.defaults.pendingRemovedNotice != nil,
                      hasWarnings: !coordinator.defaults.pendingWarnings.isEmpty,
                      anyServerAdvertisesPush: Self.anyServerAdvertisesPush(store.servers)) {
      statusSection
      if let record = coordinator.pairingRecord, !record.capabilitySuspended {
        PreferencesRows(preferences: record.preferences, isPendingSync: record.isPendingSync,
                        onChange: { coordinator.setPreferences($0) })
      }
      if !coordinator.defaults.pendingWarnings.isEmpty {
        WarningsSection(warnings: coordinator.defaults.pendingWarnings,
                        onDismiss: { coordinator.dismissWarning(id: $0) })
      }
    }
  }

  /// Pure visibility rule.
  /// - A pairing exists: always visible, including while the capability is suspended.
  /// - A removed notice or a warning is pending: visible, so it stays readable.
  /// - Otherwise visible only when some saved server's latest handshake lists `push`.
  nonisolated static func isVisible(hasPairing: Bool, removedNoticePending: Bool, hasWarnings: Bool,
                        anyServerAdvertisesPush: Bool) -> Bool {
    hasPairing || removedNoticePending || hasWarnings || anyServerAdvertisesPush
  }

  /// Reads `SavedServer.lastHandshake.capabilities`, which is observable through `store.servers`.
  /// `ConnectionStore.capabilities(of:)` also reads the active server's in-memory handshake, which is not observed
  /// and would not re-render this view.
  nonisolated static func anyServerAdvertisesPush(_ servers: [SavedServer]) -> Bool {
    servers.contains { $0.lastHandshake?.capabilities.contains(KnownCapability.push) == true }
  }

  private var pushServerName: String? {
    coordinator.pushServerID.flatMap { id in store.servers.first { $0.id == id }?.nickname }
  }
}

// MARK: - Status group

extension NotificationsSettingsSection {
  @ViewBuilder var statusSection: some View {
    let status = coordinator.status
    Section {
      VStack(alignment: .leading, spacing: 8) {
        NotificationStatusLabel(status: status, serverName: pushServerName)
        ForEach(Array(NotificationStatusDetail.lines(for: status, serverName: pushServerName,
                                                     lastError: coordinator.pairingRecord?.lastError?.code)
                        .enumerated()), id: \.offset) { _, line in
          Text(line)
            .font(.subheadline)
            .foregroundStyle(Tone.supportingText)
            .fixedSize(horizontal: false, vertical: true)
        }
      }
      .accessibilityElement(children: .combine)
      .accessibilityIdentifier("notifications.status")

      if let name = pushServerName {
        AdaptiveStack(spacing: 8) {
          Text(NotificationsStrings.pushServerLabel)
          Spacer(minLength: 8)
          Text(verbatim: name)
            .foregroundStyle(Tone.supportingText)
            .multilineTextAlignment(.trailing)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("notifications.server")
      }

      if status == .needsPermission {
        openSettingsLink
      } else if coordinator.pairingRecord != nil, coordinator.permission?.timeSensitiveOff == true {
        TimeSensitiveNote()
        openSettingsLink
      }

      if status == .removedByServer {
        Button { coordinator.acknowledgeRemovedNotice() } label: { Text(NotificationsStrings.dismiss) }
          .accessibilityIdentifier("notifications.removed.dismiss")
      }

      if coordinator.pairingRecord != nil {
        turnOffRow
      }
    } header: {
      // On the header, not the section: a section identifier replaces its rows' identifiers.
      Text(NotificationsStrings.sectionHeader)
        .foregroundStyle(Tone.supportingText)
        .accessibilityIdentifier("notifications.header")
    }
  }

  private var openSettingsLink: some View {
    Link(destination: coordinator.notificationSettingsURL) {
      Label { Text(NotificationsStrings.openSettings) } icon: { Image(systemName: "gear") }
    }
    .accessibilityHint(Text(NotificationsStrings.openSettingsHint))
    .accessibilityIdentifier("notifications.openSettings")
  }
}

// MARK: - Turn off

extension NotificationsSettingsSection {
  /// Progress while the turn-off runs (never a disabled button), else the destructive button and its dialog.
  @ViewBuilder var turnOffRow: some View {
    if coordinator.isTurningOff {
      HStack(spacing: 8) {
        ProgressView().accessibilityHidden(true)
        Text(NotificationsStrings.turnOffProgress)
      }
      .accessibilityElement(children: .combine)
      .accessibilityAddTraits(.updatesFrequently)
      .accessibilityIdentifier("notifications.turnOff.progress")
    } else {
      Button(role: .destructive) { confirmingTurnOff = true } label: {
        // The danger tone's foreground: the system destructive red is below AA (4.5:1) on the grouped row.
        Text(NotificationsStrings.turnOffButton).foregroundStyle(Tone.danger.foreground)
      }
      .accessibilityIdentifier("notifications.turnOff")
      .confirmationDialog(
        Text(NotificationsStrings.turnOffTitle(server: pushServerName ?? "")),
        isPresented: $confirmingTurnOff,
        titleVisibility: .visible
      ) {
        Button(role: .destructive) { coordinator.turnOff() } label: { Text(NotificationsStrings.turnOffConfirm) }
          .accessibilityIdentifier("notifications.turnOff.confirm")
        Button(role: .cancel) {} label: { Text(NotificationsStrings.cancel) }
          .accessibilityIdentifier("notifications.turnOff.cancel")
      } message: {
        Text(NotificationsStrings.turnOffMessage(server: pushServerName ?? ""))
      }
      .closesForAppRoutes(isPresented: $confirmingTurnOff)
    }
  }
}

/// The informational Time Sensitive note: an `.info` dot label with an icon and text, never a problem tone.
struct TimeSensitiveNote: View {
  var body: some View {
    StatusLabel(StatusPresentation(tone: .info, label: NotificationsStrings.timeSensitiveNote,
                                   symbol: "moon", variant: .dot))
      .accessibilityIdentifier("notifications.timeSensitiveNote")
  }
}

/// The explanation shown under the status.
enum NotificationStatusDetail {
  /// Lines in display order. Never empty. `lastError` refines `registrationFailed` only.
  static func lines(for status: NotificationStatus, serverName: String?,
                    lastError: RegistrationErrorCode?) -> [LocalizedStringResource] {
    switch status {
    case .off:
      return [NotificationsStrings.detailOff]
    case .needsPermission:
      return [NotificationsStrings.detailNeedsPermission]
    case .unavailableOnServer:
      return [NotificationsStrings.detailUnavailable]
    case .removedByServer:
      return [NotificationsStrings.detailRemoved]
    case .registrationFailed:
      switch lastError {
      case .apnsUnavailable?:
        return [NotificationsStrings.detailRegistrationFailedAPNs, NotificationsStrings.detailRegistrationFailed]
      case .storage?:
        return [NotificationsStrings.detailRegistrationFailedStorage, NotificationsStrings.detailRegistrationFailed]
      default:
        return [NotificationsStrings.detailRegistrationFailed]
      }
    case .refreshOverdue(let lastSuccess):
      guard let lastSuccess else { return [NotificationsStrings.detailRefreshOverdueNever] }
      return [NotificationsStrings.detailRefreshOverdue(
        time: lastSuccess.formatted(date: .abbreviated, time: .shortened))]
    case .preferencesPendingSync, .on:
      // Pending sync is explained beside the preferences, so the status group needs only the server line.
      return serverName.map { [NotificationsStrings.detailOn(server: $0)] } ?? [NotificationsStrings.detailOnUnnamed]
    case .settingUp:
      return serverName.map { [NotificationsStrings.detailSettingUp(server: $0)] }
        ?? [NotificationsStrings.detailSettingUpUnnamed]
    }
  }
}

// MARK: - Warnings

/// Persisted warnings, newest first, each dismissible.
struct WarningsSection: View {
  let warnings: [PushWarning]
  let onDismiss: @MainActor (UUID) -> Void

  var body: some View {
    Section {
      ForEach(warnings.sorted { $0.at > $1.at }) { warning in
        PushWarningRow(warning: warning, onDismiss: { onDismiss(warning.id) })
      }
    } header: {
      Text(NotificationsStrings.warningsHeader)
        .foregroundStyle(Tone.supportingText)
        .accessibilityIdentifier("notifications.warnings.header")
    }
  }
}

/// One persisted warning: a `.warn` dot, the message, when it happened and a bordered Dismiss.
struct PushWarningRow: View {
  let warning: PushWarning
  let onDismiss: @MainActor () -> Void

  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      VStack(alignment: .leading, spacing: 4) {
        StatusLabel(StatusPresentation(tone: .warn, label: title, symbol: "exclamationmark.triangle", variant: .dot))
        Text(message)
          .font(.footnote)
          .foregroundStyle(Tone.supportingText)
          .fixedSize(horizontal: false, vertical: true)
        Text(warning.at.formatted(date: .abbreviated, time: .shortened))
          .font(.footnote)
          .foregroundStyle(Tone.supportingText)
      }
      .accessibilityElement(children: .combine)
      Button { onDismiss() } label: { Text(NotificationsStrings.dismiss) }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("notifications.warning.\(warning.id.uuidString).dismiss")
    }
    .accessibilityElement(children: .contain)
    .accessibilityIdentifier("notifications.warning.\(warning.id.uuidString)")
  }

  private var title: LocalizedStringResource {
    switch warning.kind {
    case .oldServerMaySend(let nickname): NotificationsStrings.warningOldServerTitle(server: nickname)
    }
  }

  private var message: LocalizedStringResource {
    switch warning.kind {
    case .oldServerMaySend(let nickname): NotificationsStrings.warningOldServerMessage(server: nickname)
    }
  }
}
