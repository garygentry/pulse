import AppShell
import ConnectionStore
import Foundation
import NotificationsCore
import PulseKit
import SwiftUI

/// The secret-free values Diagnostics shows. Built by a pure function, and no field can carry a credential, pairing
/// token or APNs token: there is no such field.
struct NotificationDiagnosticsSnapshot: Equatable, Sendable {
  var pushServerName: String?
  /// The device id as the server's device list shows it.
  var deviceID: String?
  var status: NotificationStatus
  /// The confirmed environment, or the build's while push is off.
  var environment: PushEnvironment
  var lastRefreshAt: Date?
  var lastError: RegistrationErrorSummary?
  /// `nil` while push is off.
  var pendingSync: Bool?
  var permission: PermissionSnapshot?
  var lastBackgroundRunAt: Date?

  static func make(pushServerName: String?, record: PairingRecord?, status: NotificationStatus,
                   buildEnvironment: PushEnvironment, permission: PermissionSnapshot?,
                   defaults: PushDefaults) -> NotificationDiagnosticsSnapshot {
    NotificationDiagnosticsSnapshot(
      pushServerName: pushServerName,
      deviceID: record?.deviceID,
      status: status,
      environment: record?.environment ?? buildEnvironment,
      lastRefreshAt: record?.lastRefreshAt,
      lastError: record?.lastError,
      pendingSync: record?.isPendingSync,
      permission: permission,
      lastBackgroundRunAt: defaults.lastBackgroundRunAt)
  }

  /// Technical tokens shown verbatim, as Diagnostics shows case names, e.g.
  /// `authorized · lockScreen on · notificationCenter on · alerts on · timeSensitive off`.
  var permissionSummary: String? {
    guard let p = permission else { return nil }
    func token(_ s: PermissionSnapshot.Setting) -> String {
      switch s {
      case .enabled: "on"
      case .disabled: "off"
      case .notSupported: "n/a"
      }
    }
    let auth: String = switch p.authorization {
    case .notDetermined: "notDetermined"
    case .denied: "denied"
    case .authorized: "authorized"
    case .provisional: "provisional"
    case .ephemeral: "ephemeral"
    }
    return [auth, "lockScreen \(token(p.lockScreen))", "notificationCenter \(token(p.notificationCenter))",
            "alerts \(token(p.alertStyle))", "timeSensitive \(token(p.timeSensitive))"].joined(separator: " · ")
  }
}

/// The Diagnostics › Notifications section (the diagnostics contribution's content). Follows the Settings section's
/// visibility rule, so Diagnostics shows no trace of the feature when no saved server advertises `push` and push is
/// off with nothing to report.
struct NotificationDiagnosticsSection: View {
  let coordinator: NotificationsCoordinator
  @Environment(ConnectionStore.self) private var store

  var body: some View {
    if NotificationsSettingsSection.isVisible(
      hasPairing: coordinator.pairingRecord != nil,
      removedNoticePending: coordinator.defaults.pendingRemovedNotice != nil,
      hasWarnings: !coordinator.defaults.pendingWarnings.isEmpty,
      anyServerAdvertisesPush: NotificationsSettingsSection.anyServerAdvertisesPush(store.servers)) {
      section
    }
  }

  @ViewBuilder private var section: some View {
    let s = NotificationDiagnosticsSnapshot.make(
      pushServerName: coordinator.pushServerID.flatMap { id in store.servers.first { $0.id == id }?.nickname },
      record: coordinator.pairingRecord, status: coordinator.status,
      buildEnvironment: coordinator.buildEnvironment, permission: coordinator.permission,
      defaults: coordinator.defaults)
    Section {
      NotificationDiagnosticsRow(NotificationsStrings.diagPushServer, id: "diagnostics.notifications.server") {
        if let name = s.pushServerName { Text(verbatim: name) } else { Text(NotificationsStrings.diagNone) }
      }
      if let deviceID = s.deviceID {
        NotificationDiagnosticsRow(NotificationsStrings.diagDeviceID, id: "diagnostics.notifications.deviceID") {
          Text(verbatim: deviceID).font(.body.monospaced())
        }
      }
      NotificationDiagnosticsRow(NotificationsStrings.diagState, id: "diagnostics.notifications.state") {
        NotificationStatusLabel(status: s.status, serverName: s.pushServerName)
      }
      NotificationDiagnosticsRow(NotificationsStrings.diagEnvironment, id: "diagnostics.notifications.environment") {
        Text(verbatim: s.environment.rawValue)
      }
      NotificationDiagnosticsRow(NotificationsStrings.diagLastRefresh, id: "diagnostics.notifications.lastRefresh") {
        if let at = s.lastRefreshAt { Text(verbatim: Self.format(at)) } else { Text(NotificationsStrings.diagNever) }
      }
      NotificationDiagnosticsRow(NotificationsStrings.diagLastError, id: "diagnostics.notifications.lastError") {
        if let e = s.lastError {
          Text(verbatim: "\(e.code.rawValue) · \(Self.format(e.at))")
        } else {
          Text(NotificationsStrings.diagNone)
        }
      }
      if let pending = s.pendingSync {
        NotificationDiagnosticsRow(NotificationsStrings.diagPendingSync, id: "diagnostics.notifications.pending") {
          Text(pending ? NotificationsStrings.diagYes : NotificationsStrings.diagNo)
        }
      }
      NotificationDiagnosticsRow(NotificationsStrings.diagPermission, id: "diagnostics.notifications.permission") {
        if let summary = s.permissionSummary { Text(verbatim: summary) } else { Text(NotificationsStrings.diagNone) }
      }
      NotificationDiagnosticsRow(NotificationsStrings.diagLastBackground,
                                 id: "diagnostics.notifications.lastBackground") {
        if let at = s.lastBackgroundRunAt {
          Text(verbatim: Self.format(at))
        } else {
          Text(NotificationsStrings.diagNever)
        }
      }
    } header: {
      Text(NotificationsStrings.diagHeader)
        .foregroundStyle(Tone.supportingText)
        .accessibilityIdentifier("diagnostics.notifications")
    }
  }

  private static func format(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .standard) }
}

/// Same shape as the built-in Diagnostics rows.
private struct NotificationDiagnosticsRow<Value: View>: View {
  private let label: LocalizedStringResource
  private let id: String
  private let value: Value

  init(_ label: LocalizedStringResource, id: String, @ViewBuilder value: () -> Value) {
    self.label = label
    self.id = id
    self.value = value()
  }

  var body: some View {
    AdaptiveStack(spacing: 8) {
      Text(label)
      Spacer(minLength: 8)
      value
        .foregroundStyle(Tone.supportingText)
        .multilineTextAlignment(.trailing)
        .textSelection(.enabled)
    }
    .accessibilityElement(children: .combine)
    .accessibilityIdentifier(id)
  }
}
