import Foundation
import NotificationsCore
import PulseKit

/// Notifications' resource bundle and display strings: the only file in the module with display literals. Each member
/// is a literal-key initialiser call, so string extraction fills `Localizable.xcstrings`.
enum NotificationsStrings {
  static var bundle: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }

  // MARK: Switch helpers

  /// The inline message for a display-name problem.
  static func displayNameProblem(_ problem: DisplayNameProblem) -> LocalizedStringResource {
    switch problem {
    case .empty: displayNameEmpty
    case .tooLong: displayNameTooLong
    case .invalidCharacters: displayNameInvalid
    }
  }

  /// The cause line of a pairing result. `server` is the link's server nickname.
  static func resultCause(_ kind: PairingResultKind, server: String) -> LocalizedStringResource {
    switch kind {
    case .redeem(.redeemed, registration: .ok?): resultSuccessTitle(server: server)
    case .redeem(.redeemed, _): resultNotRegisteredCause
    case .redeem(.tokenRefused, _): resultTokenRefusedCause
    case .redeem(.capReached, _): resultCapReachedCause(server: server)
    case .redeem(.rateLimited, _): resultRateLimitedCause(server: server)
    case .redeem(.pushUnavailable, _): resultPushUnavailableCause(server: server)
    case .redeem(.notSetUp, _): resultNotSetUpCause(server: server)
    case .redeem(.unreachable, _): resultUnreachableCause(server: server)
    case .redeem(.timedOut, _): resultTimedOutCause(server: server)
    case .redeem(.serverError, _): resultServerErrorCause(server: server)
    case .redeem(.storageFailed, _): resultStorageFailedCause
    case .serverRemoved: resultServerRemovedCause
    case .notReady: resultNotReadyCause
    }
  }

  /// The next step of a pairing result; `nil` where the cause already says what to do (redeemed, `serverRemoved`,
  /// `notReady`).
  static func resultNextStep(_ kind: PairingResultKind) -> LocalizedStringResource? {
    switch kind {
    case .redeem(.redeemed, _), .serverRemoved, .notReady: nil
    case .redeem(.tokenRefused, _): resultTokenRefusedNext
    case .redeem(.capReached, _): resultCapReachedNext
    case .redeem(.rateLimited, _): resultRateLimitedNext
    case .redeem(.pushUnavailable, _): resultPushUnavailableNext
    case .redeem(.notSetUp, _): resultNotSetUpNext
    case .redeem(.unreachable, _), .redeem(.timedOut, _): resultUnreachableNext
    case .redeem(.serverError, _): resultServerErrorNext
    case .redeem(.storageFailed, _): resultStorageFailedNext
    }
  }

  // MARK: Status labels and indicator
  /// Notification status label: push is not enabled for any server. PRD copy.
  static var statusOff: LocalizedStringResource {
    LocalizedStringResource("notifications.status.off", defaultValue: "Off", bundle: bundle,
                            comment: "Notification status label: push is not enabled for any server. PRD copy.")
  }
  /// Notification status label: notifications for Pulse are turned off in iOS Settings. PRD copy.
  static var statusNeedsPermission: LocalizedStringResource {
    LocalizedStringResource("notifications.status.needsPermission", defaultValue: "Needs permission (iOS Settings)", bundle: bundle,
                            comment: "Notification status label: notifications for Pulse are turned off in iOS Settings. PRD copy.")
  }
  /// Notification status label: this iPhone is paired and its first registration is in progress. PRD copy.
  static var statusSettingUp: LocalizedStringResource {
    LocalizedStringResource("notifications.status.settingUp", defaultValue: "Setting up", bundle: bundle,
                            comment: "Notification status label: this iPhone is paired and its first registration is in progress. PRD copy.")
  }
  /// Notification status label: healthy. The argument is the push server's nickname. PRD copy.
  static func statusOn(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.status.on %@", defaultValue: "On for \(server)", bundle: bundle,
                            comment: "Notification status label: healthy. The argument is the push server's nickname. PRD copy.")
  }
  /// Notification status label: healthy, when the push server's nickname is unknown. PRD copy.
  static var statusOnUnnamed: LocalizedStringResource {
    LocalizedStringResource("notifications.status.onUnnamed", defaultValue: "On", bundle: bundle,
                            comment: "Notification status label: healthy, when the push server's nickname is unknown. PRD copy.")
  }
  /// Notification status label: changed severity preferences have not reached the server yet. PRD copy.
  static var statusPendingSync: LocalizedStringResource {
    LocalizedStringResource("notifications.status.pendingSync", defaultValue: "Preferences pending sync", bundle: bundle,
                            comment: "Notification status label: changed severity preferences have not reached the server yet. PRD copy.")
  }
  /// Notification status label: the registration has not been refreshed for more than 14 days. PRD copy.
  static var statusRefreshOverdue: LocalizedStringResource {
    LocalizedStringResource("notifications.status.refreshOverdue", defaultValue: "Refresh overdue", bundle: bundle,
                            comment: "Notification status label: the registration has not been refreshed for more than 14 days. PRD copy.")
  }
  /// Notification status label: the push server no longer offers notifications. PRD copy.
  static var statusUnavailable: LocalizedStringResource {
    LocalizedStringResource("notifications.status.unavailable", defaultValue: "Unavailable on this server", bundle: bundle,
                            comment: "Notification status label: the push server no longer offers notifications. PRD copy.")
  }
  /// Notification status label: the server revoked this iPhone. PRD copy.
  static var statusRemoved: LocalizedStringResource {
    LocalizedStringResource("notifications.status.removed", defaultValue: "Removed by the server", bundle: bundle,
                            comment: "Notification status label: the server revoked this iPhone. PRD copy.")
  }
  /// Notification status label: this iPhone could not register with the push server. PRD copy.
  static var statusRegistrationFailed: LocalizedStringResource {
    LocalizedStringResource("notifications.status.registrationFailed", defaultValue: "Registration failed", bundle: bundle,
                            comment: "Notification status label: this iPhone could not register with the push server. PRD copy.")
  }
  /// VoiceOver value of the Settings tab when a notification problem needs attention.
  static var indicatorAttention: LocalizedStringResource {
    LocalizedStringResource("notifications.indicator.attention", defaultValue: "Notifications need attention", bundle: bundle,
                            comment: "VoiceOver value of the Settings tab when a notification problem needs attention.")
  }

  // MARK: Section
  /// Header of the Notifications section in Settings.
  static var sectionHeader: LocalizedStringResource {
    LocalizedStringResource("notifications.section.header", defaultValue: "Notifications", bundle: bundle,
                            comment: "Header of the Notifications section in Settings.")
  }
  /// Settings › Notifications row label; the value is the nickname of the server that sends notifications.
  static var pushServerLabel: LocalizedStringResource {
    LocalizedStringResource("notifications.section.pushServer", defaultValue: "Push server", bundle: bundle,
                            comment: "Settings › Notifications row label; the value is the nickname of the server that sends notifications.")
  }
  /// Settings › Notifications explanation under the Off status: how to turn notifications on.
  static var detailOff: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.off", defaultValue: "To turn on notifications, create a pairing link for this iPhone in the Pulse web UI or with the Pulse CLI, then scan it with this iPhone.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Off status: how to turn notifications on.")
  }
  /// Settings › Notifications explanation under the Needs permission status. PRD copy.
  static var detailNeedsPermission: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.needsPermission", defaultValue: "Notifications are turned off in iOS Settings. This iPhone is still registered, so notifications resume as soon as you turn them back on.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Needs permission status. PRD copy.")
  }
  /// Settings › Notifications explanation under the Setting up status. The argument is the push server's nickname.
  static func detailSettingUp(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.detail.settingUp %@", defaultValue: "Registering this iPhone with \(server).", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Setting up status. The argument is the push server's nickname.")
  }
  /// Settings › Notifications explanation under the Setting up status when the server's nickname is unknown.
  static var detailSettingUpUnnamed: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.settingUpUnnamed", defaultValue: "Registering this iPhone with the server.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Setting up status when the server's nickname is unknown.")
  }
  /// Settings › Notifications explanation under the On status. The argument is the push server's nickname.
  static func detailOn(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.detail.on %@", defaultValue: "\(server) sends notifications to this iPhone.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the On status. The argument is the push server's nickname.")
  }
  /// Settings › Notifications explanation under the On status when the server's nickname is unknown.
  static var detailOnUnnamed: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.onUnnamed", defaultValue: "The push server sends notifications to this iPhone.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the On status when the server's nickname is unknown.")
  }
  /// Settings › Notifications explanation under the Refresh overdue status. The argument is a relative time, such as 3 weeks ago.
  static func detailRefreshOverdue(time: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.detail.refreshOverdue %@", defaultValue: "This iPhone's registration was last refreshed \(time). If Pulse can't refresh it, the server may eventually stop sending notifications.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Refresh overdue status. The argument is a relative time, such as 3 weeks ago.")
  }
  /// Settings › Notifications explanation under the Refresh overdue status when no refresh ever succeeded.
  static var detailRefreshOverdueNever: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.refreshOverdue.never", defaultValue: "This iPhone's registration hasn't been refreshed. If Pulse can't refresh it, the server may eventually stop sending notifications.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Refresh overdue status when no refresh ever succeeded.")
  }
  /// Settings › Notifications explanation under the Unavailable on this server status. PRD copy.
  static var detailUnavailable: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.unavailable", defaultValue: "Notifications unavailable on this server. Pulse keeps this iPhone's pairing and resumes notifications automatically when the server offers them again.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Unavailable on this server status. PRD copy.")
  }
  /// Settings › Notifications explanation under the Removed by the server status. PRD copy.
  static var detailRemoved: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.removed", defaultValue: "Off: this phone was removed by the server. To turn notifications back on, create a new pairing link in the web UI or CLI and scan it.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Removed by the server status. PRD copy.")
  }
  /// Settings › Notifications explanation under the Registration failed status.
  static var detailRegistrationFailed: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.registrationFailed", defaultValue: "This iPhone isn't registered for notifications. Pulse tries again the next time the app becomes active.", bundle: bundle,
                            comment: "Settings › Notifications explanation under the Registration failed status.")
  }
  /// Settings › Notifications cause line under Registration failed: Apple's push service gave no device token.
  static var detailRegistrationFailedAPNs: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.registrationFailed.apns", defaultValue: "Apple's push service didn't provide a device token for this iPhone.", bundle: bundle,
                            comment: "Settings › Notifications cause line under Registration failed: Apple's push service gave no device token.")
  }
  /// Settings › Notifications cause line under Registration failed: saving on the device failed.
  static var detailRegistrationFailedStorage: LocalizedStringResource {
    LocalizedStringResource("notifications.detail.registrationFailed.storage", defaultValue: "Pulse couldn't save its notification settings on this iPhone.", bundle: bundle,
                            comment: "Settings › Notifications cause line under Registration failed: saving on the device failed.")
  }
  /// Button that opens the iOS notification settings for Pulse.
  static var openSettings: LocalizedStringResource {
    LocalizedStringResource("notifications.openSettings", defaultValue: "Open iOS Settings", bundle: bundle,
                            comment: "Button that opens the iOS notification settings for Pulse.")
  }
  /// VoiceOver hint of the Open iOS Settings button.
  static var openSettingsHint: LocalizedStringResource {
    LocalizedStringResource("notifications.openSettings.hint", defaultValue: "Opens the notification settings for Pulse.", bundle: bundle,
                            comment: "VoiceOver hint of the Open iOS Settings button.")
  }
  /// Settings › Notifications informational note when Time Sensitive notifications are off in iOS Settings.
  static var timeSensitiveNote: LocalizedStringResource {
    LocalizedStringResource("notifications.timeSensitive.note", defaultValue: "Time Sensitive notifications are off for Pulse, so critical alerts won't break through Focus.", bundle: bundle,
                            comment: "Settings › Notifications informational note when Time Sensitive notifications are off in iOS Settings.")
  }
  /// Settings › Notifications destructive button that unpairs this iPhone from the push server.
  static var turnOffButton: LocalizedStringResource {
    LocalizedStringResource("notifications.turnOff.button", defaultValue: "Turn off notifications", bundle: bundle,
                            comment: "Settings › Notifications destructive button that unpairs this iPhone from the push server.")
  }
  /// Title of the turn-off confirmation dialog. The argument is the push server's nickname.
  static func turnOffTitle(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.turnOff.title %@", defaultValue: "Turn off notifications from \(server)?", bundle: bundle,
                            comment: "Title of the turn-off confirmation dialog. The argument is the push server's nickname.")
  }
  /// Message of the turn-off confirmation dialog. The argument is the push server's nickname.
  static func turnOffMessage(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.turnOff.message %@", defaultValue: "\(server) will stop sending notifications to this iPhone, and its notifications will be removed. To turn them back on, you'll need a new pairing link.", bundle: bundle,
                            comment: "Message of the turn-off confirmation dialog. The argument is the push server's nickname.")
  }
  /// Destructive confirm button of the turn-off confirmation dialog.
  static var turnOffConfirm: LocalizedStringResource {
    LocalizedStringResource("notifications.turnOff.confirm", defaultValue: "Turn Off", bundle: bundle,
                            comment: "Destructive confirm button of the turn-off confirmation dialog.")
  }
  /// Settings › Notifications progress row while notifications are being turned off.
  static var turnOffProgress: LocalizedStringResource {
    LocalizedStringResource("notifications.turnOff.progress", defaultValue: "Turning off notifications…", bundle: bundle,
                            comment: "Settings › Notifications progress row while notifications are being turned off.")
  }
  /// Button that dismisses a notification warning or the removed-by-server status.
  static var dismiss: LocalizedStringResource {
    LocalizedStringResource("notifications.common.dismiss", defaultValue: "Dismiss", bundle: bundle,
                            comment: "Button that dismisses a notification warning or the removed-by-server status.")
  }
  /// Cancel button of a notifications confirmation dialog.
  static var cancel: LocalizedStringResource {
    LocalizedStringResource("notifications.common.cancel", defaultValue: "Cancel", bundle: bundle,
                            comment: "Cancel button of a notifications confirmation dialog.")
  }
  /// Button that closes a notifications sheet.
  static var done: LocalizedStringResource {
    LocalizedStringResource("notifications.common.done", defaultValue: "Done", bundle: bundle,
                            comment: "Button that closes a notifications sheet.")
  }

  // MARK: Preferences
  /// Header of the per-severity notification switches in Settings › Notifications.
  static var prefsHeader: LocalizedStringResource {
    LocalizedStringResource("notifications.prefs.header", defaultValue: "Notify me about", bundle: bundle,
                            comment: "Header of the per-severity notification switches in Settings › Notifications.")
  }
  /// Detail under the Critical severity switch: how critical notifications are delivered.
  static var prefsCriticalDetail: LocalizedStringResource {
    LocalizedStringResource("notifications.prefs.critical.detail", defaultValue: "Time Sensitive: can break through Focus.", bundle: bundle,
                            comment: "Detail under the Critical severity switch: how critical notifications are delivered.")
  }
  /// Detail under the Warning severity switch: how warning notifications are delivered.
  static var prefsWarningDetail: LocalizedStringResource {
    LocalizedStringResource("notifications.prefs.warning.detail", defaultValue: "Delivered as a standard notification.", bundle: bundle,
                            comment: "Detail under the Warning severity switch: how warning notifications are delivered.")
  }
  /// Detail under the Info severity switch: how info notifications are delivered.
  static var prefsInfoDetail: LocalizedStringResource {
    LocalizedStringResource("notifications.prefs.info.detail", defaultValue: "Delivered quietly, without sound.", bundle: bundle,
                            comment: "Detail under the Info severity switch: how info notifications are delivered.")
  }
  /// Row label: changed severity preferences have not reached the server yet.
  static var prefsPendingLabel: LocalizedStringResource {
    LocalizedStringResource("notifications.prefs.pending", defaultValue: "Pending sync", bundle: bundle,
                            comment: "Row label: changed severity preferences have not reached the server yet.")
  }
  /// Explanation under the Pending sync row of the notification preferences.
  static var prefsPendingDetail: LocalizedStringResource {
    LocalizedStringResource("notifications.prefs.pending.detail", defaultValue: "The server is still using your previous settings. Pulse sends your change at the next successful refresh.", bundle: bundle,
                            comment: "Explanation under the Pending sync row of the notification preferences.")
  }
  /// Footer of the notification preferences: how alerts with an unrecognised severity are handled.
  static var prefsUnknownNote: LocalizedStringResource {
    LocalizedStringResource("notifications.prefs.unknownNote", defaultValue: "Alerts with an unknown severity are treated as Warning by the server.", bundle: bundle,
                            comment: "Footer of the notification preferences: how alerts with an unrecognised severity are handled.")
  }

  // MARK: Warnings
  /// Header of the notification warnings list in Settings › Notifications.
  static var warningsHeader: LocalizedStringResource {
    LocalizedStringResource("notifications.warnings.header", defaultValue: "Warnings", bundle: bundle,
                            comment: "Header of the notification warnings list in Settings › Notifications.")
  }
  /// Warning title (Settings row and banner) after unregistering from a former push server failed. The argument is that server's nickname.
  static func warningOldServerTitle(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.warning.oldServer.title %@", defaultValue: "\(server) may keep sending notifications", bundle: bundle,
                            comment: "Warning title (Settings row and banner) after unregistering from a former push server failed. The argument is that server's nickname.")
  }
  /// Warning message (Settings row and banner) after unregistering from a former push server failed. The argument is that server's nickname.
  static func warningOldServerMessage(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.warning.oldServer.message %@", defaultValue: "Pulse couldn't unregister this iPhone from \(server). Notifications and the app badge may keep coming from it until you revoke this iPhone there in the web UI or CLI, or until it expires after 90 days without contact.", bundle: bundle,
                            comment: "Warning message (Settings row and banner) after unregistering from a former push server failed. The argument is that server's nickname.")
  }

  // MARK: Pairing
  /// Title of the sheet that confirms turning on notifications from a pairing link. The argument is the server's nickname.
  static func pairingEnableTitle(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.enable.title %@", defaultValue: "Turn on notifications from \(server)?", bundle: bundle,
                            comment: "Title of the sheet that confirms turning on notifications from a pairing link. The argument is the server's nickname.")
  }
  /// Message of the turn-on confirmation sheet, above the device name field.
  static var pairingEnableMessage: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.enable.message", defaultValue: "Pulse will ask iOS for permission to show notifications, then pair this iPhone with the server. The server lists this iPhone under the name below.", bundle: bundle,
                            comment: "Message of the turn-on confirmation sheet, above the device name field.")
  }
  /// Confirm button of the turn-on confirmation sheet.
  static var pairingEnableConfirm: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.enable.confirm", defaultValue: "Turn On", bundle: bundle,
                            comment: "Confirm button of the turn-on confirmation sheet.")
  }
  /// Move confirmation title. The first argument is the current push server's nickname, the second the new server's. PRD copy.
  static func pairingMoveTitle(from: String, to: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.move.title %1$@ %2$@", defaultValue: "Move notifications from \(from) to \(to)?", bundle: bundle,
                            comment: "Move confirmation title. The first argument is the current push server's nickname, the second the new server's. PRD copy.")
  }
  /// Move confirmation message. The first argument is the current push server's nickname, the second the new server's.
  static func pairingMoveMessage(from: String, to: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.move.message %1$@ %2$@", defaultValue: "\(from) will stop sending notifications to this iPhone, and its notifications will be removed. If pairing with \(to) fails, notifications stay off until you scan a new pairing link.", bundle: bundle,
                            comment: "Move confirmation message. The first argument is the current push server's nickname, the second the new server's.")
  }
  /// Confirm button of the move confirmation sheet.
  static var pairingMoveConfirm: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.move.confirm", defaultValue: "Move", bundle: bundle,
                            comment: "Confirm button of the move confirmation sheet.")
  }
  /// Re-pair confirmation title. The argument is the server's nickname. PRD copy.
  static func pairingRepairTitle(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.repair.title %@", defaultValue: "Re-pair this phone with \(server)?", bundle: bundle,
                            comment: "Re-pair confirmation title. The argument is the server's nickname. PRD copy.")
  }
  /// Re-pair confirmation message. The argument is the server's nickname.
  static func pairingRepairMessage(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.repair.message %@", defaultValue: "Pulse replaces this iPhone's pairing with \(server). Use this after the phone was removed on the server. If pairing fails, notifications stay off until you scan a new pairing link.", bundle: bundle,
                            comment: "Re-pair confirmation message. The argument is the server's nickname.")
  }
  /// Confirm button of the re-pair confirmation sheet.
  static var pairingRepairConfirm: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.repair.confirm", defaultValue: "Re-pair", bundle: bundle,
                            comment: "Confirm button of the re-pair confirmation sheet.")
  }
  /// Button that declines a pairing confirmation; nothing changes.
  static var pairingDecline: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.decline", defaultValue: "Not Now", bundle: bundle,
                            comment: "Button that declines a pairing confirmation; nothing changes.")
  }
  /// Label of the text field for the name the server lists this iPhone under.
  static var displayNameLabel: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.displayName.label", defaultValue: "Device name", bundle: bundle,
                            comment: "Label of the text field for the name the server lists this iPhone under.")
  }
  /// Footer under the device name field explaining the allowed characters and length.
  static var displayNameFooter: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.displayName.footer", defaultValue: "The server lists this iPhone under this name. Use letters, numbers, spaces and ' ’ . - _ ( ) #, up to 64 bytes.", bundle: bundle,
                            comment: "Footer under the device name field explaining the allowed characters and length.")
  }
  /// Inline problem under the device name field: the name is empty.
  static var displayNameEmpty: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.displayName.empty", defaultValue: "Enter a name for this iPhone.", bundle: bundle,
                            comment: "Inline problem under the device name field: the name is empty.")
  }
  /// Inline problem under the device name field: the name is over 64 bytes.
  static var displayNameTooLong: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.displayName.tooLong", defaultValue: "This name is too long. Use a shorter name.", bundle: bundle,
                            comment: "Inline problem under the device name field: the name is over 64 bytes.")
  }
  /// Inline problem under the device name field: the name contains characters the server rejects.
  static var displayNameInvalid: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.displayName.invalid", defaultValue: "This name has characters the server doesn't accept. Use letters, numbers, spaces and ' ’ . - _ ( ) #.", bundle: bundle,
                            comment: "Inline problem under the device name field: the name contains characters the server rejects.")
  }
  /// Pairing sheet progress text while permission and pairing are in progress. The argument is the server's nickname.
  static func pairingWorking(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.working %@", defaultValue: "Setting up notifications from \(server)…", bundle: bundle,
                            comment: "Pairing sheet progress text while permission and pairing are in progress. The argument is the server's nickname.")
  }
  /// Title of the pairing sheet step shown when iOS does not allow Pulse notifications.
  static var permissionTitle: LocalizedStringResource {
    LocalizedStringResource("notifications.permission.title", defaultValue: "Notifications are off for Pulse", bundle: bundle,
                            comment: "Title of the pairing sheet step shown when iOS does not allow Pulse notifications.")
  }
  /// Cause on the permission guidance step of the pairing sheet.
  static var permissionMessage: LocalizedStringResource {
    LocalizedStringResource("notifications.permission.message", defaultValue: "iOS isn't allowing Pulse to show notifications, so the pairing link wasn't used.", bundle: bundle,
                            comment: "Cause on the permission guidance step of the pairing sheet.")
  }
  /// Next step on the permission guidance step of the pairing sheet.
  static var permissionNextStep: LocalizedStringResource {
    LocalizedStringResource("notifications.permission.nextStep", defaultValue: "Turn on notifications for Pulse in iOS Settings, then scan a new pairing link.", bundle: bundle,
                            comment: "Next step on the permission guidance step of the pairing sheet.")
  }
  /// Pairing result title after a successful pairing. The argument is the server's nickname.
  static func resultSuccessTitle(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.success.title %@", defaultValue: "Notifications set up for \(server)", bundle: bundle,
                            comment: "Pairing result title after a successful pairing. The argument is the server's nickname.")
  }
  /// Pairing result title after pairing failed.
  static var resultFailureTitle: LocalizedStringResource {
    LocalizedStringResource("notifications.result.failure.title", defaultValue: "Notifications weren't turned on", bundle: bundle,
                            comment: "Pairing result title after pairing failed.")
  }
  /// Small heading above the next step on a failed pairing result.
  static var resultNextStepLabel: LocalizedStringResource {
    LocalizedStringResource("notifications.result.nextStep", defaultValue: "What to do", bundle: bundle,
                            comment: "Small heading above the next step on a failed pairing result.")
  }
  /// Pairing result cause: the server refused the pairing link.
  static var resultTokenRefusedCause: LocalizedStringResource {
    LocalizedStringResource("notifications.result.tokenRefused.cause", defaultValue: "The server refused this pairing link. It may be invalid, expired or already used.", bundle: bundle,
                            comment: "Pairing result cause: the server refused the pairing link.")
  }
  /// Pairing result next step after the server refused the pairing link.
  static var resultTokenRefusedNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.tokenRefused.next", defaultValue: "Create a new pairing link in the web UI or CLI, then scan it.", bundle: bundle,
                            comment: "Pairing result next step after the server refused the pairing link.")
  }
  /// Pairing result cause: the server has too many paired devices. The argument is the server's nickname.
  static func resultCapReachedCause(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.capReached.cause %@", defaultValue: "\(server) has reached its limit of paired devices.", bundle: bundle,
                            comment: "Pairing result cause: the server has too many paired devices. The argument is the server's nickname.")
  }
  /// Pairing result next step after the device limit was reached.
  static var resultCapReachedNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.capReached.next", defaultValue: "Revoke a device you no longer use in the web UI or CLI, then scan a new pairing link.", bundle: bundle,
                            comment: "Pairing result next step after the device limit was reached.")
  }
  /// Pairing result cause: too many attempts. The argument is the server's nickname.
  static func resultRateLimitedCause(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.rateLimited.cause %@", defaultValue: "Too many pairing attempts. \(server) has cancelled its outstanding pairing links.", bundle: bundle,
                            comment: "Pairing result cause: too many attempts. The argument is the server's nickname.")
  }
  /// Pairing result next step after too many pairing attempts.
  static var resultRateLimitedNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.rateLimited.next", defaultValue: "Wait a few minutes, then create and scan a new pairing link.", bundle: bundle,
                            comment: "Pairing result next step after too many pairing attempts.")
  }
  /// Pairing result cause: the server's push service is temporarily unavailable. The argument is the server's nickname.
  static func resultPushUnavailableCause(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.pushUnavailable.cause %@", defaultValue: "Notifications are temporarily unavailable on \(server).", bundle: bundle,
                            comment: "Pairing result cause: the server's push service is temporarily unavailable. The argument is the server's nickname.")
  }
  /// Pairing result next step when push is temporarily unavailable on the server.
  static var resultPushUnavailableNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.pushUnavailable.next", defaultValue: "Try again later with a new pairing link.", bundle: bundle,
                            comment: "Pairing result next step when push is temporarily unavailable on the server.")
  }
  /// Pairing result cause: the server has no push notifications configured. The argument is the server's nickname.
  static func resultNotSetUpCause(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.notSetUp.cause %@", defaultValue: "Notifications aren't set up on \(server).", bundle: bundle,
                            comment: "Pairing result cause: the server has no push notifications configured. The argument is the server's nickname.")
  }
  /// Pairing result next step when the server has no push notifications configured.
  static var resultNotSetUpNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.notSetUp.next", defaultValue: "Set up push notifications on the server, then scan a new pairing link.", bundle: bundle,
                            comment: "Pairing result next step when the server has no push notifications configured.")
  }
  /// Pairing result cause: the server could not be reached. The argument is the server's nickname.
  static func resultUnreachableCause(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.unreachable.cause %@", defaultValue: "Pulse couldn't reach \(server).", bundle: bundle,
                            comment: "Pairing result cause: the server could not be reached. The argument is the server's nickname.")
  }
  /// Pairing result next step after the server could not be reached or did not answer in time.
  static var resultUnreachableNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.unreachable.next", defaultValue: "Scan a new pairing link once this iPhone is connected to the server.", bundle: bundle,
                            comment: "Pairing result next step after the server could not be reached or did not answer in time.")
  }
  /// Pairing result cause: the server did not answer in time. The argument is the server's nickname.
  static func resultTimedOutCause(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.timedOut.cause %@", defaultValue: "\(server) didn't respond in time.", bundle: bundle,
                            comment: "Pairing result cause: the server did not answer in time. The argument is the server's nickname.")
  }
  /// Pairing result hint after a timeout. The argument is the device name that was sent to the server.
  static func resultOrphanHint(displayName: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.timedOut.orphan %@", defaultValue: "The server may have recorded this iPhone anyway. If an extra “\(displayName)” entry appears in its device list, revoke it in the web UI or CLI.", bundle: bundle,
                            comment: "Pairing result hint after a timeout. The argument is the device name that was sent to the server.")
  }
  /// Pairing result cause: the server failed with an error. The argument is the server's nickname.
  static func resultServerErrorCause(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.serverError.cause %@", defaultValue: "\(server) couldn't complete the pairing.", bundle: bundle,
                            comment: "Pairing result cause: the server failed with an error. The argument is the server's nickname.")
  }
  /// Pairing result next step after a server error.
  static var resultServerErrorNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.serverError.next", defaultValue: "Scan a new pairing link. If it keeps failing, check the server's logs.", bundle: bundle,
                            comment: "Pairing result next step after a server error.")
  }
  /// Pairing result cause: saving the pairing on the device failed.
  static var resultStorageFailedCause: LocalizedStringResource {
    LocalizedStringResource("notifications.result.storageFailed.cause", defaultValue: "Pulse couldn't save the pairing on this iPhone.", bundle: bundle,
                            comment: "Pairing result cause: saving the pairing on the device failed.")
  }
  /// Pairing result next step after saving the pairing on the device failed.
  static var resultStorageFailedNext: LocalizedStringResource {
    LocalizedStringResource("notifications.result.storageFailed.next", defaultValue: "Scan a new pairing link to try again.", bundle: bundle,
                            comment: "Pairing result next step after saving the pairing on the device failed.")
  }
  /// Pairing result line after a failed move or re-pair: the previous server was already released. The argument is that server's nickname.
  static func resultReleased(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.released %@", defaultValue: "Notifications from \(server) were turned off before pairing failed, so notifications are off now. Scan a new pairing link for either server to turn them back on.", bundle: bundle,
                            comment: "Pairing result line after a failed move or re-pair: the previous server was already released. The argument is that server's nickname.")
  }
  /// Pairing result cause: the server was removed from the app during pairing.
  static var resultServerRemovedCause: LocalizedStringResource {
    LocalizedStringResource("notifications.result.serverRemoved.cause", defaultValue: "The server was removed while setting up notifications. Nothing was sent to it.", bundle: bundle,
                            comment: "Pairing result cause: the server was removed from the app during pairing.")
  }
  /// Pairing result cause: the app was not ready in time; nothing was sent.
  static var resultNotReadyCause: LocalizedStringResource {
    LocalizedStringResource("notifications.result.notReady.cause", defaultValue: "Pulse is still starting. Wait a moment, then scan a new pairing link.", bundle: bundle,
                            comment: "Pairing result cause: the app was not ready in time; nothing was sent.")
  }
  /// Pairing result cause: paired with the server, but the first registration did not succeed yet.
  static var resultNotRegisteredCause: LocalizedStringResource {
    LocalizedStringResource("notifications.result.notRegistered.cause", defaultValue: "Paired, but not registered yet. Pulse will retry when it next refreshes.", bundle: bundle,
                            comment: "Pairing result cause: paired with the server, but the first registration did not succeed yet.")
  }
  /// Pairing result warning row: unregistering from the former push server failed. The argument is that server's nickname.
  static func resultOldServerWarning(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.result.oldServer %@", defaultValue: "\(server) may keep sending notifications until this phone is revoked there.", bundle: bundle,
                            comment: "Pairing result warning row: unregistering from the former push server failed. The argument is that server's nickname.")
  }
  /// Placeholder used in place of a server nickname that could not be read, as in Move notifications from this server to Home lab?
  static var pairingUnknownServer: LocalizedStringResource {
    LocalizedStringResource("notifications.pairing.unknownServer", defaultValue: "this server", bundle: bundle,
                            comment: "Placeholder used in place of a server nickname that could not be read, as in Move notifications from this server to Home lab?")
  }

  // MARK: Payload-only view
  /// Navigation title of the sheet that shows a tapped notification's own content.
  static var payloadNavTitle: LocalizedStringResource {
    LocalizedStringResource("notifications.payload.title", defaultValue: "Notification", bundle: bundle,
                            comment: "Navigation title of the sheet that shows a tapped notification's own content.")
  }
  /// Label on the notification-content sheet: the content comes from the notification because its server cannot be reached. PRD copy.
  static var payloadLabelUnreachable: LocalizedStringResource {
    LocalizedStringResource("notifications.payload.label.unreachable", defaultValue: "From notification · Server unreachable", bundle: bundle,
                            comment: "Label on the notification-content sheet: the content comes from the notification because its server cannot be reached. PRD copy.")
  }
  /// Label on the notification-content sheet: the notification came from a server that no longer sends to this iPhone. PRD copy.
  static var payloadLabelNoLongerConnected: LocalizedStringResource {
    LocalizedStringResource("notifications.payload.label.noLongerConnected", defaultValue: "From notification · Server no longer connected", bundle: bundle,
                            comment: "Label on the notification-content sheet: the notification came from a server that no longer sends to this iPhone. PRD copy.")
  }
  /// Alert status on the notification-content sheet: the alert is firing.
  static var payloadFiring: LocalizedStringResource {
    LocalizedStringResource("notifications.payload.status.firing", defaultValue: "Firing", bundle: bundle,
                            comment: "Alert status on the notification-content sheet: the alert is firing.")
  }
  /// Alert status on the notification-content sheet: the alert has resolved.
  static var payloadResolved: LocalizedStringResource {
    LocalizedStringResource("notifications.payload.status.resolved", defaultValue: "Resolved", bundle: bundle,
                            comment: "Alert status on the notification-content sheet: the alert has resolved.")
  }
  /// Row label on the notification-content sheet; the value is the server's nickname.
  static var payloadServer: LocalizedStringResource {
    LocalizedStringResource("notifications.payload.server", defaultValue: "Server", bundle: bundle,
                            comment: "Row label on the notification-content sheet; the value is the server's nickname.")
  }
  /// Row label on the notification-content sheet; the value is when the notification arrived.
  static var payloadReceived: LocalizedStringResource {
    LocalizedStringResource("notifications.payload.received", defaultValue: "Received", bundle: bundle,
                            comment: "Row label on the notification-content sheet; the value is when the notification arrived.")
  }
  /// Note on the notification-content sheet: the live alert opens automatically. The argument is the server's nickname.
  static func payloadHandoff(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.payload.handoff %@", defaultValue: "Pulse opens the live alert when \(server) is reachable.", bundle: bundle,
                            comment: "Note on the notification-content sheet: the live alert opens automatically. The argument is the server's nickname.")
  }

  // MARK: Server-list marker
  /// Small marker under the push server's row in the Settings server list.
  static var markerLabel: LocalizedStringResource {
    LocalizedStringResource("notifications.marker.label", defaultValue: "Notifications", bundle: bundle,
                            comment: "Small marker under the push server's row in the Settings server list.")
  }
  /// VoiceOver label of the marker under the push server's row in the Settings server list.
  static var markerA11y: LocalizedStringResource {
    LocalizedStringResource("notifications.marker.a11y", defaultValue: "Sends notifications to this iPhone", bundle: bundle,
                            comment: "VoiceOver label of the marker under the push server's row in the Settings server list.")
  }

  // MARK: Diagnostics
  /// Header of the Notifications group in Settings › Diagnostics.
  static var diagHeader: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.header", defaultValue: "Notifications", bundle: bundle,
                            comment: "Header of the Notifications group in Settings › Diagnostics.")
  }
  /// Diagnostics row label: the nickname of the server that sends notifications.
  static var diagPushServer: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.pushServer", defaultValue: "Push server", bundle: bundle,
                            comment: "Diagnostics row label: the nickname of the server that sends notifications.")
  }
  /// Diagnostics row label: the identifier the server gave this iPhone.
  static var diagDeviceID: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.deviceID", defaultValue: "Device ID", bundle: bundle,
                            comment: "Diagnostics row label: the identifier the server gave this iPhone.")
  }
  /// Diagnostics row label: the current notification status.
  static var diagState: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.state", defaultValue: "Registration state", bundle: bundle,
                            comment: "Diagnostics row label: the current notification status.")
  }
  /// Diagnostics row label: Apple's push environment, sandbox or production.
  static var diagEnvironment: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.environment", defaultValue: "Push environment", bundle: bundle,
                            comment: "Diagnostics row label: Apple's push environment, sandbox or production.")
  }
  /// Diagnostics row label: when the registration was last refreshed successfully.
  static var diagLastRefresh: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.lastRefresh", defaultValue: "Last successful refresh", bundle: bundle,
                            comment: "Diagnostics row label: when the registration was last refreshed successfully.")
  }
  /// Diagnostics row label: the last registration error code and time.
  static var diagLastError: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.lastError", defaultValue: "Last registration error", bundle: bundle,
                            comment: "Diagnostics row label: the last registration error code and time.")
  }
  /// Diagnostics row label: whether changed preferences still have to reach the server.
  static var diagPendingSync: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.pendingSync", defaultValue: "Preferences pending sync", bundle: bundle,
                            comment: "Diagnostics row label: whether changed preferences still have to reach the server.")
  }
  /// Diagnostics row label: the iOS notification permission summary.
  static var diagPermission: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.permission", defaultValue: "iOS permission", bundle: bundle,
                            comment: "Diagnostics row label: the iOS notification permission summary.")
  }
  /// Diagnostics row label: when the last background refresh ran.
  static var diagLastBackground: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.lastBackground", defaultValue: "Last background refresh", bundle: bundle,
                            comment: "Diagnostics row label: when the last background refresh ran.")
  }
  /// Diagnostics value when there is nothing to show, such as no push server or no error.
  static var diagNone: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.none", defaultValue: "None", bundle: bundle,
                            comment: "Diagnostics value when there is nothing to show, such as no push server or no error.")
  }
  /// Diagnostics value for a time that has never happened.
  static var diagNever: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.never", defaultValue: "Never", bundle: bundle,
                            comment: "Diagnostics value for a time that has never happened.")
  }
  /// Diagnostics value: yes.
  static var diagYes: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.answer-yes", defaultValue: "Yes", bundle: bundle,
                            comment: "Diagnostics value: yes.")
  }
  /// Diagnostics value: no.
  static var diagNo: LocalizedStringResource {
    LocalizedStringResource("notifications.diag.answer-no", defaultValue: "No", bundle: bundle,
                            comment: "Diagnostics value: no.")
  }

  // MARK: Notices
  /// Title of the banner shown once after the server revoked this iPhone.
  static var noticeRemovedTitle: LocalizedStringResource {
    LocalizedStringResource("notifications.notice.removed.title", defaultValue: "Notifications turned off", bundle: bundle,
                            comment: "Title of the banner shown once after the server revoked this iPhone.")
  }
  /// Message of the banner shown once after the server revoked this iPhone. The argument is the server's nickname.
  static func noticeRemovedMessage(server: String) -> LocalizedStringResource {
    LocalizedStringResource("notifications.notice.removed.message %@", defaultValue: "\(server) removed this iPhone, so its notifications have stopped. To turn them back on, scan a new pairing link from the web UI or CLI.", bundle: bundle,
                            comment: "Message of the banner shown once after the server revoked this iPhone. The argument is the server's nickname.")
  }
}
