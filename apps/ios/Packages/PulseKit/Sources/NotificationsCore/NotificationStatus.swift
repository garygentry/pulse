import Foundation
import PulseKit

/// The single status the Notifications section shows. Cases are declared in precedence order; `off` is last. `on`
/// carries no server: the app layer names it from the device identity's server.
public enum NotificationStatus: Sendable, Equatable, Hashable {
  /// The server refused the credential (401). Shown until re-pairing or the notice is dismissed.
  case removedByServer
  /// iOS permission is off: denied, never determined, or every alert presentation disabled.
  case needsPermission
  /// The push server stopped advertising `push`, or a push route answered 405.
  case unavailableOnServer
  /// Never registered, the APNs token is unavailable, a storage write failed, or the last PUT carrying an unconfirmed
  /// APNs token failed.
  case registrationFailed
  /// No successful refresh for 14 days; `lastSuccess` is `lastRefreshAt ?? registeredAt`.
  case refreshOverdue(lastSuccess: Date?)
  /// Desired preferences differ from the last confirmed ones.
  case preferencesPendingSync
  /// Redeemed; first registration in flight.
  case settingUp
  /// Registered and healthy.
  case on
  /// No pairing and no pending removed notice.
  case off

  /// `true` for removedByServer, needsPermission, unavailableOnServer, registrationFailed and refreshOverdue.
  /// Exhaustive switch: a new case must be classified to compile.
  public var isProblem: Bool {
    switch self {
    case .removedByServer, .needsPermission, .unavailableOnServer, .registrationFailed, .refreshOverdue:
      true
    case .preferencesPendingSync, .settingUp, .on, .off:
      false
    }
  }
}

/// iOS notification permission, reduced to what the status needs. Built by the app's notification center client.
public struct PermissionSnapshot: Sendable, Equatable {
  /// Mirrors `UNAuthorizationStatus`.
  public enum Authorization: Sendable, Equatable, CaseIterable { case notDetermined, denied, authorized, provisional, ephemeral }
  /// Mirrors `UNNotificationSetting`.
  public enum Setting: Sendable, Equatable, CaseIterable { case enabled, disabled, notSupported }

  /// The app's notification authorization status.
  public var authorization: Authorization
  /// Whether alerts show on the lock screen.
  public var lockScreen: Setting
  /// Whether alerts show in Notification Center.
  public var notificationCenter: Setting
  /// `.disabled` stands for `UNAlertStyle.none`.
  public var alertStyle: Setting
  /// Whether Time Sensitive notifications are allowed.
  public var timeSensitive: Setting

  public init(
    authorization: Authorization, lockScreen: Setting, notificationCenter: Setting, alertStyle: Setting,
    timeSensitive: Setting
  ) {
    self.authorization = authorization
    self.lockScreen = lockScreen
    self.notificationCenter = notificationCenter
    self.alertStyle = alertStyle
    self.timeSensitive = timeSensitive
  }

  /// Pushes will not be presented: authorisation denied or never determined (a reinstall resets permission while the
  /// Keychain pairing survives), or lock screen, notification center and banners (`alertStyle`) all disabled.
  /// `.notSupported` never counts as disabled. Provisional and ephemeral authorisation present notifications.
  public var isOff: Bool {
    switch authorization {
    case .denied, .notDetermined:
      return true
    case .authorized, .provisional, .ephemeral:
      return lockScreen == .disabled && notificationCenter == .disabled && alertStyle == .disabled
    }
  }

  /// Only Time Sensitive is disabled: an informational note that critical alerts will not break through Focus.
  /// Never a problem state, and `false` whenever `isOff` (the stronger message wins).
  public var timeSensitiveOff: Bool { !isOff && timeSensitive == .disabled }
}

/// Everything `StatusResolver` reads. Built by the Notifications module from the pairing record, the permission
/// snapshot and the clock. A value type so the resolver is a pure function.
public struct StatusInputs: Sendable, Equatable {
  /// A pairing record exists for the located push server.
  public var hasPairing: Bool
  /// The latest permission read; `nil` before the first read (treated as not off).
  public var permission: PermissionSnapshot?
  /// The pairing record's capability-suspended flag.
  public var capabilitySuspended: Bool
  /// The server has never confirmed a registration (`confirmedPreferences == nil`).
  public var neverRegistered: Bool
  /// A registration is in flight or queued for a pairing that has never registered.
  public var registrationInFlight: Bool
  /// The pairing's last error is of a kind that forces `registrationFailed` (APNs unavailable, storage).
  public var hardFailure: Bool
  /// The current APNs token differs from the confirmed one and the last PUT failed.
  public var tokenUnconfirmed: Bool
  /// The pairing record's last successful refresh.
  public var lastRefreshAt: Date?
  /// The pairing record's first successful registration.
  public var registeredAt: Date?
  /// `confirmedPreferences != nil && preferences != confirmedPreferences`.
  public var preferencesPending: Bool
  /// A removed-by-server notice is waiting to be dismissed.
  public var removedNoticePending: Bool
  /// The resolver's clock reading; injected so the resolver is deterministic.
  public var now: Date

  /// Public so the Notifications module can build inputs (a synthesised memberwise init would be internal).
  public init(
    hasPairing: Bool, permission: PermissionSnapshot?, capabilitySuspended: Bool, neverRegistered: Bool,
    registrationInFlight: Bool, hardFailure: Bool, tokenUnconfirmed: Bool, lastRefreshAt: Date?,
    registeredAt: Date?, preferencesPending: Bool, removedNoticePending: Bool, now: Date
  ) {
    self.hasPairing = hasPairing
    self.permission = permission
    self.capabilitySuspended = capabilitySuspended
    self.neverRegistered = neverRegistered
    self.registrationInFlight = registrationInFlight
    self.hardFailure = hardFailure
    self.tokenUnconfirmed = tokenUnconfirmed
    self.lastRefreshAt = lastRefreshAt
    self.registeredAt = registeredAt
    self.preferencesPending = preferencesPending
    self.removedNoticePending = removedNoticePending
    self.now = now
  }
}

/// Resolves the one status shown. Precedence, first match wins: removedByServer, needsPermission,
/// unavailableOnServer, registrationFailed, refreshOverdue, preferencesPendingSync, settingUp, on; `off` when there is
/// no pairing and no removed notice.
public enum StatusResolver {
  /// 14 days. A last success exactly this long ago is not overdue (strictly greater).
  public static let overdueAfter: TimeInterval = 14 * 24 * 60 * 60

  /// First match wins. Pure: `inputs.now` is the only clock.
  public static func resolve(_ inputs: StatusInputs) -> NotificationStatus {
    // No pairing: the removed notice, else off. A pairing with a pending notice (re-paired before dismissal) never
    // shows removedByServer.
    guard inputs.hasPairing else {
      return inputs.removedNoticePending ? .removedByServer : .off
    }
    // Permission. `nil` (not read yet) is not off.
    if inputs.permission?.isOff == true { return .needsPermission }
    if inputs.capabilitySuspended { return .unavailableOnServer }
    if inputs.hardFailure || inputs.tokenUnconfirmed || (inputs.neverRegistered && !inputs.registrationInFlight) {
      return .registrationFailed
    }
    // Overdue applies to registered pairings only.
    if !inputs.neverRegistered, let overdue = overdue(inputs) { return overdue }
    // Pending sync is ignored during setup, so settingUp stays reachable.
    if inputs.preferencesPending && !inputs.neverRegistered { return .preferencesPendingSync }
    // Never registered with a registration in flight (the not-in-flight case failed above).
    if inputs.neverRegistered { return .settingUp }
    return .on
  }

  /// `.refreshOverdue` when the last success is more than `overdueAfter` before `now`. With no date at all on a
  /// registered pairing (inconsistent record), `.refreshOverdue(lastSuccess: nil)`: an unknown last success is a
  /// problem. A last success in the future (clock moved back) is not overdue.
  static func overdue(_ inputs: StatusInputs) -> NotificationStatus? {
    guard let last = inputs.lastRefreshAt ?? inputs.registeredAt else { return .refreshOverdue(lastSuccess: nil) }
    return inputs.now.timeIntervalSince(last) > overdueAfter ? .refreshOverdue(lastSuccess: last) : nil
  }
}

extension RegistrationErrorCode {
  /// The last-error codes that force `registrationFailed` regardless of history: the APNs token never arrived, or a
  /// Keychain write failed.
  public var forcesRegistrationFailed: Bool {
    switch self {
    case .apnsUnavailable, .storage: true
    case .unreachable, .timeout, .pushUnavailable, .serverError, .decoding, .certificateUntrusted, .nonPulse: false
    }
  }
}
