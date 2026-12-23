import Foundation

/// GlanceWidgetsUI display strings. Each member is a direct `LocalizedStringResource` initialiser with literal key,
/// default value and comment, so string extraction fills this module's `Localizable.xcstrings`. The bundle is given
/// by URL because the strings are resolved in the widget extension and in the widget editor, outside this module.
public enum GlanceWidgetsStrings {
  /// Widget gallery name of the Home Screen widget.
  public static var homeDisplayName: LocalizedStringResource {
    LocalizedStringResource("widget.home.displayName", defaultValue: "Pulse",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Name of the Home Screen widget in the widget gallery.")
  }

  /// Widget gallery description of the Home Screen widget.
  public static var homeDescription: LocalizedStringResource {
    LocalizedStringResource("widget.home.description", defaultValue: "Firing alerts and health for one server.",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Description of the Home Screen widget in the widget gallery.")
  }

  /// Widget gallery name of the Lock Screen widget.
  public static var lockDisplayName: LocalizedStringResource {
    LocalizedStringResource("widget.lock.displayName", defaultValue: "Pulse",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Name of the Lock Screen widget in the widget gallery.")
  }

  /// Widget gallery description of the Lock Screen widget.
  public static var lockDescription: LocalizedStringResource {
    LocalizedStringResource("widget.lock.description", defaultValue: "Firing alert count for one server.",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Description of the Lock Screen widget in the widget gallery.")
  }

  /// Title of the widget configuration intent.
  public static var selectServerTitle: LocalizedStringResource {
    LocalizedStringResource("widget.config.selectServer.title", defaultValue: "Select Server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Title of the widget configuration that chooses which server the widget shows.")
  }

  /// Description of the widget configuration intent.
  public static var selectServerDescription: LocalizedStringResource {
    LocalizedStringResource("widget.config.selectServer.description",
                            defaultValue: "Choose which server this widget shows.",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Description of the widget configuration that chooses the widget's server.")
  }

  /// Title of the server parameter in the widget editor.
  public static var selectServerParameter: LocalizedStringResource {
    LocalizedStringResource("widget.config.selectServer.parameter", defaultValue: "Server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget editor parameter title for the server the widget shows.")
  }

  /// Display name of the server entity type.
  public static var serverEntityType: LocalizedStringResource {
    LocalizedStringResource("widget.config.serverEntity.type", defaultValue: "Server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Type name of a saved Pulse server in the widget editor.")
  }

  /// The synthetic option that follows the app's active server.
  public static var activeServerOption: LocalizedStringResource {
    LocalizedStringResource("widget.config.activeServer", defaultValue: "Active server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget editor option: the widget follows whichever server is active in the app.")
  }

  /// No servers are saved.
  public static var stateNotSetUp: LocalizedStringResource {
    LocalizedStringResource("widget.state.notSetUp", defaultValue: "Set up Pulse",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when no server is saved in the app.")
  }

  /// The pinned server was removed.
  public static var stateServerRemoved: LocalizedStringResource {
    LocalizedStringResource("widget.state.serverRemoved", defaultValue: "Server removed — edit widget",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the widget's pinned server was removed from the app.")
  }

  /// No data yet.
  public static var stateLoading: LocalizedStringResource {
    LocalizedStringResource("widget.state.loading", defaultValue: "Loading",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state before the first data arrives.")
  }

  /// Client and server versions do not match.
  public static var stateIncompatible: LocalizedStringResource {
    LocalizedStringResource("widget.state.incompatible", defaultValue: "Update needed",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the app and server contract versions are incompatible.")
  }

  /// The server could not be reached.
  public static var stateUnreachable: LocalizedStringResource {
    LocalizedStringResource("widget.state.unreachable", defaultValue: "Unreachable",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the server could not be reached.")
  }

  /// The last fetch timed out.
  public static var stateTimeout: LocalizedStringResource {
    LocalizedStringResource("widget.state.timeout", defaultValue: "Timed out",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the last fetch timed out.")
  }

  /// The server's certificate is not trusted.
  public static var stateCertificate: LocalizedStringResource {
    LocalizedStringResource("widget.state.certificate", defaultValue: "Certificate not trusted",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the server's TLS certificate is not trusted.")
  }

  /// The address is not a Pulse server.
  public static var stateNonPulse: LocalizedStringResource {
    LocalizedStringResource("widget.state.nonPulse", defaultValue: "Not a Pulse server",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the address did not answer as a Pulse server.")
  }

  /// The server answered with an error.
  public static var stateServerError: LocalizedStringResource {
    LocalizedStringResource("widget.state.serverError", defaultValue: "Server error",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the server answered with an error.")
  }

  /// The alert source is not current.
  public static var stateAlertDataNotCurrent: LocalizedStringResource {
    LocalizedStringResource("widget.state.alertDataNotCurrent", defaultValue: "Alert data not current",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the server's alert source is not current, so the count may be out of date.")
  }

  /// The alert source is not current, beside a count at large text sizes.
  public static var stateNotCurrentShort: LocalizedStringResource {
    LocalizedStringResource("widget.state.short.notCurrent", defaultValue: "Not current",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Short widget state for 'Alert data not current', shown under a firing count at large text sizes. At most 12 characters.")
  }

  /// The alert source never succeeded, beside a count at large text sizes.
  public static var stateUnavailableShort: LocalizedStringResource {
    LocalizedStringResource("widget.state.short.unavailable", defaultValue: "Unavailable",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Short widget state for 'Alert data unavailable', shown under a firing count at large text sizes. At most 12 characters.")
  }

  /// The certificate is not trusted, beside a count at large text sizes.
  public static var stateCertificateShort: LocalizedStringResource {
    LocalizedStringResource("widget.state.short.certificate", defaultValue: "Not trusted",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Short widget state for 'Certificate not trusted', shown under a firing count at large text sizes. At most 12 characters.")
  }

  /// The address is not a Pulse server, beside a count at large text sizes.
  public static var stateNonPulseShort: LocalizedStringResource {
    LocalizedStringResource("widget.state.short.nonPulse", defaultValue: "Not Pulse",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Short widget state for 'Not a Pulse server', shown under a firing count at large text sizes. At most 12 characters.")
  }

  /// The alert source never succeeded.
  public static var stateAlertDataUnavailable: LocalizedStringResource {
    LocalizedStringResource("widget.state.alertDataUnavailable", defaultValue: "Alert data unavailable",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the server's alert source has never succeeded.")
  }

  /// The data is older than the stale limit.
  public static var stateStale: LocalizedStringResource {
    LocalizedStringResource("widget.state.stale", defaultValue: "Stale",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the shown data is older than 30 minutes.")
  }

  /// Current data with no firing alerts.
  public static var stateAllClear: LocalizedStringResource {
    LocalizedStringResource("widget.state.allClear", defaultValue: "All clear",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget state when the alert data is current and no alert is firing.")
  }

  /// Spoken marker for a widget pinned to a non-active server.
  public static var pinned: LocalizedStringResource {
    LocalizedStringResource("widget.pinned", defaultValue: "pinned",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Spoken after the server name when the widget is pinned to a server that is not the active one.")
  }

  /// VoiceOver: no data yet.
  public static var accessibilityNoData: LocalizedStringResource {
    LocalizedStringResource("widget.a11y.noData", defaultValue: "No data yet.",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver sentence when the widget has never had data from its server.")
  }

  /// "{n} firing".
  public static func stateFiring(_ count: Int) -> LocalizedStringResource {
    let text = String(count)
    return LocalizedStringResource("widget.state.firing %@", defaultValue: "\(text) firing",
                                   bundle: .atURL(Bundle.module.bundleURL),
                                   comment: "Widget state: number of firing alerts. The argument is the count.")
  }

  /// Drawn in place of a count when the state has none (circular).
  public static var noCount: LocalizedStringResource {
    LocalizedStringResource("widget.count.none", defaultValue: "–",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Drawn in place of the firing count when the widget has no count to show (loading, unreachable with no data).")
  }

  /// "{n} firing · stale": the inline and rectangular text when the count is older than the stale limit.
  public static func firingStale(_ count: Int) -> LocalizedStringResource {
    let text = String(count)
    return LocalizedStringResource("widget.state.firingStale %@", defaultValue: "\(text) firing · stale",
                                   bundle: .atURL(Bundle.module.bundleURL),
                                   comment: "Lock Screen widget text: the last known firing count, marked stale. The argument is the count.")
  }

  /// "+{n} more": firing alerts not shown in the list.
  public static func moreAlerts(_ count: Int) -> LocalizedStringResource {
    let text = String(count)
    return LocalizedStringResource("widget.list.more %@", defaultValue: "+\(text) more",
                                   bundle: .atURL(Bundle.module.bundleURL),
                                   comment: "Widget list footer: how many firing alerts are not shown. The argument is the count.")
  }

  /// "As of {time}".
  public static func asOf(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("widget.asOf %@", defaultValue: "As of \(time)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Widget footer: when the shown data was fetched. The argument is a time, or a date and time.")
  }

  /// VoiceOver: the server nickname.
  public static func accessibilityNickname(_ nickname: String) -> LocalizedStringResource {
    LocalizedStringResource("widget.a11y.nickname %@", defaultValue: "\(nickname).",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver sentence naming the widget's server. The argument is the server nickname.")
  }

  /// VoiceOver: the server nickname, pinned.
  public static func accessibilityNicknamePinned(_ nickname: String) -> LocalizedStringResource {
    LocalizedStringResource("widget.a11y.nicknamePinned %@", defaultValue: "\(nickname), pinned.",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver sentence naming the widget's server when it is pinned to a non-active server. The argument is the server nickname.")
  }

  /// VoiceOver: the last known firing count.
  public static func accessibilityCount(_ count: Int) -> LocalizedStringResource {
    let text = String(count)
    return LocalizedStringResource("widget.a11y.count %@", defaultValue: "\(text) firing.",
                                   bundle: .atURL(Bundle.module.bundleURL),
                                   comment: "VoiceOver sentence: the last known number of firing alerts. The argument is the count.")
  }

  /// VoiceOver: the state text as a sentence.
  public static func accessibilityState(_ state: String) -> LocalizedStringResource {
    LocalizedStringResource("widget.a11y.state %@", defaultValue: "\(state).",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver sentence: the widget state text. The argument is the state text.")
  }

  /// VoiceOver: the data age.
  public static func accessibilityAge(_ age: String) -> LocalizedStringResource {
    LocalizedStringResource("widget.a11y.age %@", defaultValue: "Data from \(age).",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver sentence: how old the shown data is. The argument is a relative time such as 42 minutes ago.")
  }

  /// VoiceOver: an alert row without a target.
  public static func accessibilityRow(_ first: String, _ second: String) -> LocalizedStringResource {
    LocalizedStringResource("widget.a11y.row %@ %@", defaultValue: "\(first), \(second)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver label of an alert row without a target. Arguments: severity, alert name.")
  }

  /// VoiceOver label of an alert row with a target. Arguments: severity, alert name, target.
  public static func accessibilityRowTarget(_ first: String, _ second: String, _ third: String)
    -> LocalizedStringResource {
    LocalizedStringResource("widget.a11y.rowTarget %@ %@ %@",
                            defaultValue: "\(first), \(second), \(third)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver label of an alert row with a target. Arguments: severity, alert name, target.")
  }

  /// The combined VoiceOver label of a widget: "{nickname}, pinned. 3 firing. Stale. Data from 42 minutes ago."
  /// - Parameters:
  ///   - nickname: the server nickname; nil when the widget has no server.
  ///   - pinned: true when the widget is pinned to a server that is not the active one.
  ///   - state: the state text (the badge label).
  ///   - count: a last known firing count the state text does not already say; nil otherwise.
  ///   - age: the relative age of the shown data; nil when there is none.
  public static func accessibilitySummary(nickname: String?, pinned: Bool, state: String, count: Int?,
                                          age: String?) -> String {
    var parts: [String] = []
    if let nickname {
      parts.append(String(localized: pinned ? accessibilityNicknamePinned(nickname) : accessibilityNickname(nickname)))
    }
    if let count { parts.append(String(localized: accessibilityCount(count))) }
    parts.append(String(localized: accessibilityState(state)))
    if let age { parts.append(String(localized: accessibilityAge(age))) }
    return parts.joined(separator: " ")
  }

  // MARK: Control Center

  /// Name of the Control Center control that shows the active server's firing alert count.
  public static var controlDisplayName: LocalizedStringResource {
    LocalizedStringResource("control.firing.displayName", defaultValue: "Firing alerts",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Name of the Control Center control that shows the active server's firing alert count.")
  }

  /// Description of the firing control in the Control Center gallery.
  public static var controlDescription: LocalizedStringResource {
    LocalizedStringResource("control.firing.description", defaultValue: "Firing alert count for the active server.",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Description of the firing control in the Control Center gallery.")
  }

  /// Control Center label: the current firing alert count. The argument is the count.
  public static func controlFiring(_ count: Int) -> LocalizedStringResource {
    let text = String(count)
    return LocalizedStringResource("control.firing.count %@", defaultValue: "\(text) firing",
                                   bundle: .atURL(Bundle.module.bundleURL),
                                   comment: "Control Center label: the current firing alert count. The argument is the count.")
  }

  /// Control Center label: the last known firing alert count, marked stale. The argument is the count.
  public static func controlStale(_ count: Int) -> LocalizedStringResource {
    let text = String(count)
    return LocalizedStringResource("control.firing.stale %@", defaultValue: "Stale · \(text)",
                                   bundle: .atURL(Bundle.module.bundleURL),
                                   comment: "Control Center label: the last known firing alert count, marked stale. The argument is the count.")
  }

  /// Control Center label when no firing count is available.
  public static var controlUnavailable: LocalizedStringResource {
    LocalizedStringResource("control.firing.unavailable", defaultValue: "Unavailable",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Control Center label when no firing count is available.")
  }

  /// Control Center label when no server is saved; tapping opens set-up.
  public static var controlSetUp: LocalizedStringResource {
    LocalizedStringResource("control.firing.setUp", defaultValue: "Set up Pulse",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Control Center label when no server is saved; tapping opens set-up.")
  }

  // MARK: Live Activity

  /// Acknowledged
  public static var liveActivityChipAcknowledged: LocalizedStringResource {
    LocalizedStringResource("liveActivity.chip.acknowledged", defaultValue: "Acknowledged",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity state chip: the alert is acknowledged.")
  }

  /// Silenced
  public static var liveActivityChipSilenced: LocalizedStringResource {
    LocalizedStringResource("liveActivity.chip.silenced", defaultValue: "Silenced",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity state chip: the alert is silenced.")
  }

  /// Resolved
  public static var liveActivityChipResolved: LocalizedStringResource {
    LocalizedStringResource("liveActivity.chip.resolved", defaultValue: "Resolved",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity state chip: the alert has resolved.")
  }

  /// Not current
  public static var liveActivityNotCurrent: LocalizedStringResource {
    LocalizedStringResource("liveActivity.chip.notCurrent", defaultValue: "Not current",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity chip shown when the activity could not be updated recently.")
  }

  /// Firing for
  public static var liveActivityFiringFor: LocalizedStringResource {
    LocalizedStringResource("liveActivity.firingFor", defaultValue: "Firing for",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity label before the running duration since the alert started firing.")
  }

  /// Not updated in the last 15 minutes
  public static var liveActivityNotUpdated: LocalizedStringResource {
    LocalizedStringResource("liveActivity.notUpdated", defaultValue: "Not updated in the last 15 minutes",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity line shown while the activity is stale.")
  }

  /// Acknowledge
  public static var liveActivityAcknowledge: LocalizedStringResource {
    LocalizedStringResource("liveActivity.button.acknowledge", defaultValue: "Acknowledge",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity button that acknowledges the alert.")
  }

  /// Unfollow
  public static var liveActivityUnfollow: LocalizedStringResource {
    LocalizedStringResource("liveActivity.button.unfollow", defaultValue: "Unfollow",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity button that stops following the alert.")
  }

  /// Acknowledge Alert
  public static var liveActivityAcknowledgeIntentTitle: LocalizedStringResource {
    LocalizedStringResource("liveActivity.intent.acknowledge.title", defaultValue: "Acknowledge Alert",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Title of the intent that acknowledges an alert from its Live Activity.")
  }

  /// Unfollow Alert
  public static var liveActivityUnfollowIntentTitle: LocalizedStringResource {
    LocalizedStringResource("liveActivity.intent.unfollow.title", defaultValue: "Unfollow Alert",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Title of the intent that stops following an alert from its Live Activity.")
  }

  /// Since {time}
  public static func liveActivitySince(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.since %@", defaultValue: "Since \(time)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity line shown in place of the running duration while stale. The argument is a time.")
  }

  /// Acknowledged by {name}
  public static func liveActivityAcknowledgedBy(_ name: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.acknowledgedBy %@", defaultValue: "Acknowledged by \(name)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity line: who acknowledged the alert. The argument is a display name.")
  }

  /// Silenced until {time}
  public static func liveActivitySilencedUntil(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.silencedUntil %@", defaultValue: "Silenced until \(time)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity line: when the alert's silence ends. The argument is a time.")
  }

  /// Resolved {time}
  public static func liveActivityResolved(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.resolved %@", defaultValue: "Resolved \(time)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "Live Activity line: when the alert resolved. The argument is a time.")
  }

  /// firing since {time}
  public static func liveActivityFiringSince(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.a11y.firingSince %@", defaultValue: "firing since \(time)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver part of the Live Activity label: when the alert started firing. The argument is a time.")
  }

  /// Acknowledge {name}
  public static func liveActivityAcknowledgeLabel(_ name: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.a11y.acknowledge %@", defaultValue: "Acknowledge \(name)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver label of the Live Activity Acknowledge button. The argument is the alert name.")
  }

  /// Unfollow {name}
  public static func liveActivityUnfollowLabel(_ name: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.a11y.unfollow %@", defaultValue: "Unfollow \(name)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver label of the Live Activity Unfollow button. The argument is the alert name.")
  }

  /// {text}
  public static func liveActivityAccessibilityLabel(_ text: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.a11y.label %@", defaultValue: "\(text)",
                            bundle: .atURL(Bundle.module.bundleURL),
                            comment: "VoiceOver label of a Live Activity banner, already composed from its parts. The argument is the whole label.")
  }
}
