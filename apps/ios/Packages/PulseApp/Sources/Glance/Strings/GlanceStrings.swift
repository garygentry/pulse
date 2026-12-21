import Foundation
import GlanceCore

/// Glance's resource bundle and display strings. Each member is a literal-key initialiser call so string
/// extraction fills `Localizable.xcstrings`. Members taking `server` substitute the server nickname, or
/// `writeServerFallback` when the server has none.
enum GlanceStrings {
  static var bundle: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }

  // MARK: Write controls

  /// the server
  static var writeServerFallback: LocalizedStringResource {
    LocalizedStringResource("detail.write.serverFallback", defaultValue: "the server",
                            bundle: bundle, comment: "Stands in for a server nickname in write messages when the server has none.")
  }

  /// Acknowledge and silence are available on the server notifications are paired with.
  static var detailNotPushServerFootnote: LocalizedStringResource {
    LocalizedStringResource("detail.write.notPushServerFootnote", defaultValue: "Acknowledge and silence are available on the server notifications are paired with.",
                            bundle: bundle, comment: "Footnote under alert detail on a server that is not the one notifications are paired with.")
  }

  /// This alert has no alertname label, so it can't be silenced here
  static var detailNoAlertname: LocalizedStringResource {
    LocalizedStringResource("detail.write.noAlertname", defaultValue: "This alert has no alertname label, so it can't be silenced here",
                            bundle: bundle, comment: "Shown when Silence is disabled because the alert has no alertname label.")
  }

  // MARK: Write results (server state after an applied write)

  /// Done. Refreshing the alert…
  static var resultRefreshing: LocalizedStringResource {
    LocalizedStringResource("detail.result.refreshing", defaultValue: "Done. Refreshing the alert…",
                            bundle: bundle, comment: "Write result: the server applied the write; the alert is being re-read.")
  }

  /// The alert is no longer active
  static var resultNoLongerActive: LocalizedStringResource {
    LocalizedStringResource("detail.result.noLongerActive", defaultValue: "The alert is no longer active",
                            bundle: bundle, comment: "Write result: after the write, the alert is no longer in the active list.")
  }

  /// Acknowledged by {by}
  static func resultAcknowledgedBy(_ by: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.result.acknowledgedBy %@", defaultValue: "Acknowledged by \(by)",
                            bundle: bundle, comment: "Write result: the alert is acknowledged. The argument is who acknowledged it.")
  }

  /// Acknowledged by {by} at {time}
  static func resultAcknowledgedByAt(_ by: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.result.acknowledgedByAt %@ %@", defaultValue: "Acknowledged by \(by) at \(time)",
                            bundle: bundle, comment: "Write result: the alert is acknowledged. The arguments are who acknowledged it and when.")
  }

  /// Not acknowledged
  static var resultNotAcknowledged: LocalizedStringResource {
    LocalizedStringResource("detail.result.notAcknowledged", defaultValue: "Not acknowledged",
                            bundle: bundle, comment: "Write result: the alert is not acknowledged.")
  }

  /// Silenced until {time}
  static func resultSilencedUntil(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.result.silencedUntil %@", defaultValue: "Silenced until \(time)",
                            bundle: bundle, comment: "Write result: the alert is silenced. The argument is when the silence ends.")
  }

  /// Not silenced
  static var resultNotSilenced: LocalizedStringResource {
    LocalizedStringResource("detail.result.notSilenced", defaultValue: "Not silenced",
                            bundle: bundle, comment: "Write result: the alert is not silenced.")
  }

  /// Silence expired
  static var resultSilenceExpired: LocalizedStringResource {
    LocalizedStringResource("detail.result.silenceExpired", defaultValue: "Silence expired",
                            bundle: bundle, comment: "Write result: the expired silence no longer applies to the alert.")
  }

  // MARK: Write outcomes

  /// Didn't hear back. It may have been applied — check the alert.
  static var outcomeTimedOut: LocalizedStringResource {
    LocalizedStringResource("detail.outcome.timedOut", defaultValue: "Didn't hear back. It may have been applied — check the alert.",
                            bundle: bundle, comment: "Write result: no answer before the deadline; the write may have been applied.")
  }

  /// Couldn't reach {server}
  static func outcomeUnreachable(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.outcome.unreachable %@", defaultValue: "Couldn't reach \(server)",
                            bundle: bundle, comment: "Write result: the server could not be reached. The argument is the server nickname, or “the server” when it has none.")
  }

  /// This iPhone is no longer paired with {server}
  static func outcomeDeviceUnauthorized(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.outcome.deviceUnauthorized %@", defaultValue: "This iPhone is no longer paired with \(server)",
                            bundle: bundle, comment: "Write result: the server no longer recognises this device's pairing. The argument is the server nickname, or “the server” when it has none.")
  }

  /// {server} couldn't identify you from this iPhone
  static func outcomeUntrustedIdentity(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.outcome.untrustedIdentity %@", defaultValue: "\(server) couldn't identify you from this iPhone",
                            bundle: bundle, comment: "Write result: the server could not identify the person. The argument is the server nickname, or “the server” when it has none.")
  }

  /// Writes are unavailable on {server} right now
  static func outcomeWritesUnavailable(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.outcome.writesUnavailable %@", defaultValue: "Writes are unavailable on \(server) right now",
                            bundle: bundle, comment: "Write result: the server cannot accept writes at the moment. The argument is the server nickname, or “the server” when it has none.")
  }

  /// Server error
  static var outcomeServerError: LocalizedStringResource {
    LocalizedStringResource("detail.outcome.serverError", defaultValue: "Server error",
                            bundle: bundle, comment: "Write result: the server failed or refused for a reason the operator cannot act on.")
  }

  /// {server} didn't receive this iPhone's pairing — the proxy may not forward X-Pulse-Device
  static func outcomeCrossOrigin(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.outcome.crossOrigin %@", defaultValue: "\(server) didn't receive this iPhone's pairing — the proxy may not forward X-Pulse-Device",
                            bundle: bundle, comment: "Write result: the device header did not reach the server. The argument is the server nickname, or “the server” when it has none.")
  }

  /// The proxy in front of {server} refused this iPhone
  static func outcomeProxyRefused(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.outcome.proxyRefused %@", defaultValue: "The proxy in front of \(server) refused this iPhone",
                            bundle: bundle, comment: "Write result: a proxy refused the request before it reached the server. The argument is the server nickname, or “the server” when it has none.")
  }

  /// The alert is no longer firing
  static var outcomeAlertNotFiring: LocalizedStringResource {
    LocalizedStringResource("detail.outcome.alertNotFiring", defaultValue: "The alert is no longer firing",
                            bundle: bundle, comment: "Write result: the alert stopped firing before the write.")
  }

  /// The silence already ended
  static var outcomeSilenceGone: LocalizedStringResource {
    LocalizedStringResource("detail.outcome.silenceGone", defaultValue: "The silence already ended",
                            bundle: bundle, comment: "Write result: the silence to expire had already ended.")
  }

  /// This action changed while retrying — check the alert
  static var outcomeConflict: LocalizedStringResource {
    LocalizedStringResource("detail.outcome.conflict", defaultValue: "This action changed while retrying — check the alert",
                            bundle: bundle, comment: "Write result: a retry carried a different request under the same key.")
  }

  /// The server rejected the request
  static var outcomeInvalidRequest: LocalizedStringResource {
    LocalizedStringResource("detail.outcome.invalidRequest", defaultValue: "The server rejected the request",
                            bundle: bundle, comment: "Write result: the server rejected the request body.")
  }

  /// Writes need notifications paired with this server
  static var outcomeNeedsPairing: LocalizedStringResource {
    LocalizedStringResource("detail.outcome.needsPairing", defaultValue: "Writes need notifications paired with this server",
                            bundle: bundle, comment: "Write result: nothing was sent because notifications are not paired with this server.")
  }

  // MARK: Write denials

  /// This iPhone isn't recognised by {server}
  static func denialDeviceUnrecognised(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.denial.deviceUnrecognised %@", defaultValue: "This iPhone isn't recognised by \(server)",
                            bundle: bundle, comment: "Why writes are unavailable: the server does not recognise this device. The argument is the server nickname, or “the server” when it has none.")
  }

  /// {server} doesn't accept writes from iPhone
  static func denialAuthModeNone(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.denial.authModeNone %@", defaultValue: "\(server) doesn't accept writes from iPhone",
                            bundle: bundle, comment: "Why writes are unavailable: the server runs without identity. The argument is the server nickname, or “the server” when it has none.")
  }

  /// {server} couldn't identify you from this iPhone
  static func denialNoTrustedIdentity(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.denial.noTrustedIdentity %@", defaultValue: "\(server) couldn't identify you from this iPhone",
                            bundle: bundle, comment: "Why writes are unavailable: no trusted identity reached the server. The argument is the server nickname, or “the server” when it has none.")
  }

  /// Notifications are off on {server}
  static func denialPushInactive(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.denial.pushInactive %@", defaultValue: "Notifications are off on \(server)",
                            bundle: bundle, comment: "Why writes are unavailable: the server's push gateway is off. The argument is the server nickname, or “the server” when it has none.")
  }

  /// Writes are unavailable on {server} right now
  static func denialWritesUnavailable(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.denial.writesUnavailable %@", defaultValue: "Writes are unavailable on \(server) right now",
                            bundle: bundle, comment: "Why writes are unavailable: the server's write path is unavailable. The argument is the server nickname, or “the server” when it has none.")
  }

  /// {server} didn't receive this iPhone's pairing; check that the proxy forwards X-Pulse-Device
  static func denialCredentialNotReceived(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.denial.credentialNotReceived %@", defaultValue: "\(server) didn't receive this iPhone's pairing; check that the proxy forwards X-Pulse-Device",
                            bundle: bundle, comment: "Why writes are unavailable: the device header did not reach the server. The argument is the server nickname, or “the server” when it has none.")
  }

  /// {server} doesn't support writes from iPhone
  static func denialUnsupported(_ server: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.denial.unsupported %@", defaultValue: "\(server) doesn't support writes from iPhone",
                            bundle: bundle, comment: "Why writes are unavailable: the server does not offer writes. The argument is the server nickname, or “the server” when it has none.")
  }

  // MARK: Write controls, expire sheet and silence form (labels)

  /// %@
  static func writeLine(_ text: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.write.line %@", defaultValue: "\(text)",
                            bundle: bundle, comment: "A rendered write status line already localized; passed through unchanged.")
  }

  /// Acknowledge
  static var writeAcknowledge: LocalizedStringResource {
    LocalizedStringResource("detail.write.acknowledge", defaultValue: "Acknowledge",
                            bundle: bundle, comment: "Button: acknowledge the alert.")
  }

  /// Acknowledging…
  static var writeAcknowledging: LocalizedStringResource {
    LocalizedStringResource("detail.write.acknowledging", defaultValue: "Acknowledging…",
                            bundle: bundle, comment: "Pending text while an acknowledgement is being sent.")
  }

  /// Remove acknowledgement…
  static var writeRemoveAck: LocalizedStringResource {
    LocalizedStringResource("detail.write.removeAck", defaultValue: "Remove acknowledgement…",
                            bundle: bundle, comment: "Button: remove the alert's acknowledgement (opens a confirmation).")
  }

  /// Removing…
  static var writeRemoving: LocalizedStringResource {
    LocalizedStringResource("detail.write.removing", defaultValue: "Removing…",
                            bundle: bundle, comment: "Pending text while an acknowledgement is being removed.")
  }

  /// Silence…
  static var writeSilence: LocalizedStringResource {
    LocalizedStringResource("detail.write.silence", defaultValue: "Silence…",
                            bundle: bundle, comment: "Button: open the silence form.")
  }

  /// Silencing…
  static var writeSilencing: LocalizedStringResource {
    LocalizedStringResource("detail.write.silencing", defaultValue: "Silencing…",
                            bundle: bundle, comment: "Pending text while a silence is being created.")
  }

  /// Expire
  static var writeExpire: LocalizedStringResource {
    LocalizedStringResource("detail.write.expire", defaultValue: "Expire",
                            bundle: bundle, comment: "Button: expire a silence (opens a confirmation sheet).")
  }

  /// Expiring…
  static var writeExpiring: LocalizedStringResource {
    LocalizedStringResource("detail.write.expiring", defaultValue: "Expiring…",
                            bundle: bundle, comment: "Pending text while a silence is being expired.")
  }

  /// Retry
  static var writeRetry: LocalizedStringResource {
    LocalizedStringResource("detail.write.retry", defaultValue: "Retry",
                            bundle: bundle, comment: "Button: send the same write again.")
  }

  /// Dismiss
  static var writeDismiss: LocalizedStringResource {
    LocalizedStringResource("detail.write.dismiss", defaultValue: "Dismiss",
                            bundle: bundle, comment: "Button: hide a write message.")
  }

  /// Silence again…
  static var writeSilenceAgain: LocalizedStringResource {
    LocalizedStringResource("detail.write.silenceAgain", defaultValue: "Silence again…",
                            bundle: bundle, comment: "Button: open the silence form again after a notification silence did not complete.")
  }

  /// Add a note
  static var writeAddNote: LocalizedStringResource {
    LocalizedStringResource("detail.write.addNote", defaultValue: "Add a note",
                            bundle: bundle, comment: "Disclosure that shows the optional acknowledgement note field.")
  }

  /// Note (optional)
  static var writeNotePlaceholder: LocalizedStringResource {
    LocalizedStringResource("detail.write.notePlaceholder", defaultValue: "Note (optional)",
                            bundle: bundle, comment: "Placeholder of the acknowledgement note field.")
  }

  /// Cancel
  static var writeCancel: LocalizedStringResource {
    LocalizedStringResource("detail.write.cancel", defaultValue: "Cancel",
                            bundle: bundle, comment: "Button: close without writing.")
  }

  /// This action didn't complete from the notification. Check the alert, then retry.
  static var writePendingRetry: LocalizedStringResource {
    LocalizedStringResource("detail.write.pendingRetry", defaultValue: "This action didn't complete from the notification. Check the alert, then retry.",
                            bundle: bundle, comment: "Banner when a write started from a notification did not complete.")
  }

  /// Remove the acknowledgement?
  static var writeRemoveAckTitle: LocalizedStringResource {
    LocalizedStringResource("detail.write.removeAckTitle", defaultValue: "Remove the acknowledgement?",
                            bundle: bundle, comment: "Title of the remove-acknowledgement confirmation.")
  }

  /// The alert shows as not acknowledged for everyone.
  static var writeRemoveAckMessage: LocalizedStringResource {
    LocalizedStringResource("detail.write.removeAckMessage", defaultValue: "The alert shows as not acknowledged for everyone.",
                            bundle: bundle, comment: "Message of the remove-acknowledgement confirmation.")
  }

  /// Remove
  static var writeRemoveAckConfirm: LocalizedStringResource {
    LocalizedStringResource("detail.write.removeAckConfirm", defaultValue: "Remove",
                            bundle: bundle, comment: "Destructive button of the remove-acknowledgement confirmation.")
  }

  /// %1$@/%2$@
  static func writeCounter(_ count: String, _ max: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.write.counter %@ %@", defaultValue: "\(count)/\(max)",
                            bundle: bundle, comment: "Character counter under a text field. The arguments are the count and the maximum.")
  }

  /// %1$@ of %2$@ characters
  static func writeCounterLabel(_ count: String, _ max: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.write.counterLabel %@ %@", defaultValue: "\(count) of \(max) characters",
                            bundle: bundle, comment: "VoiceOver label of a character counter. The arguments are the count and the maximum.")
  }

  /// Expire this silence?
  static var expireTitle: LocalizedStringResource {
    LocalizedStringResource("detail.expire.title", defaultValue: "Expire this silence?",
                            bundle: bundle, comment: "Title of the expire-silence sheet.")
  }

  /// Ends %@
  static func expireEnds(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.expire.ends %@", defaultValue: "Ends \(time)",
                            bundle: bundle, comment: "The silence's end time in the expire sheet. The argument is the time.")
  }

  /// Reason (optional, up to 500 characters)
  static var expireReasonPlaceholder: LocalizedStringResource {
    LocalizedStringResource("detail.expire.reasonPlaceholder", defaultValue: "Reason (optional, up to 500 characters)",
                            bundle: bundle, comment: "Placeholder of the optional expire reason field.")
  }

  /// Expire silence
  static var expireConfirm: LocalizedStringResource {
    LocalizedStringResource("detail.expire.confirm", defaultValue: "Expire silence",
                            bundle: bundle, comment: "Destructive button that expires the silence.")
  }

  /// Silence alert
  static var silenceFormTitle: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.title", defaultValue: "Silence alert",
                            bundle: bundle, comment: "Title of the silence form.")
  }

  /// Duration
  static var silenceFormDuration: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.duration", defaultValue: "Duration",
                            bundle: bundle, comment: "Silence form section: how long the silence lasts.")
  }

  /// 1 h
  static var silenceFormPreset1h: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.preset1h", defaultValue: "1 h",
                            bundle: bundle, comment: "Silence duration option: one hour.")
  }

  /// 4 h
  static var silenceFormPreset4h: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.preset4h", defaultValue: "4 h",
                            bundle: bundle, comment: "Silence duration option: four hours.")
  }

  /// 24 h
  static var silenceFormPreset24h: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.preset24h", defaultValue: "24 h",
                            bundle: bundle, comment: "Silence duration option: twenty-four hours.")
  }

  /// Custom
  static var silenceFormCustom: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.custom", defaultValue: "Custom",
                            bundle: bundle, comment: "Silence duration option: a custom end time.")
  }

  /// End time
  static var silenceFormCustomEnd: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.customEnd", defaultValue: "End time",
                            bundle: bundle, comment: "Label of the custom silence end date picker.")
  }

  /// Ends %@
  static func silenceFormEnds(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.ends %@", defaultValue: "Ends \(time)",
                            bundle: bundle, comment: "When the silence would end if submitted now. The argument is the time.")
  }

  /// Matchers
  static var silenceFormMatchers: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.matchers", defaultValue: "Matchers",
                            bundle: bundle, comment: "Silence form section: the labels the silence matches.")
  }

  /// Add matcher
  static var silenceFormAddMatcher: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.addMatcher", defaultValue: "Add matcher",
                            bundle: bundle, comment: "Menu: add one of the alert's labels as a matcher.")
  }

  /// %1$@ = %2$@
  static func silenceFormChip(_ name: String, _ value: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.chip %@ %@", defaultValue: "\(name) = \(value)",
                            bundle: bundle, comment: "A matcher chip. The arguments are the label name and value.")
  }

  /// %1$@ equals %2$@
  static func silenceFormChipLabel(_ name: String, _ value: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.chipLabel %@ %@", defaultValue: "\(name) equals \(value)",
                            bundle: bundle, comment: "VoiceOver label of a matcher chip. The arguments are the label name and value.")
  }

  /// Required
  static var silenceFormRequired: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.required", defaultValue: "Required",
                            bundle: bundle, comment: "VoiceOver hint of the alertname matcher chip, which cannot be removed.")
  }

  /// Remove
  static var silenceFormRemove: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.remove", defaultValue: "Remove",
                            bundle: bundle, comment: "Accessibility action and button that removes a matcher chip.")
  }

  /// Remove %@
  static func silenceFormRemoveChip(_ name: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.removeChip %@", defaultValue: "Remove \(name)",
                            bundle: bundle, comment: "VoiceOver label of the button removing a matcher chip. The argument is the label name.")
  }

  /// Reason
  static var silenceFormReason: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.reason", defaultValue: "Reason",
                            bundle: bundle, comment: "Silence form section: why the alert is silenced.")
  }

  /// Why (10–500 characters)
  static var silenceFormReasonPlaceholder: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.reasonPlaceholder", defaultValue: "Why (10–500 characters)",
                            bundle: bundle, comment: "Placeholder of the silence reason field.")
  }

  /// %1$@/500 characters · %2$@/512 bytes
  static func silenceFormReasonCount(_ count: String, _ bytes: String) -> LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.reasonCount %@ %@", defaultValue: "\(count)/500 characters · \(bytes)/512 bytes",
                            bundle: bundle, comment: "Silence reason counter. The arguments are the character count and the byte count including the stored prefix.")
  }

  /// Silence
  static var silenceFormSubmit: LocalizedStringResource {
    LocalizedStringResource("detail.silenceForm.submit", defaultValue: "Silence",
                            bundle: bundle, comment: "Toolbar button that creates the silence.")
  }

  // MARK: Validation

  /// The inline message for a failing validation rule. Exhaustive with no `default`: a new rule is a compile error.
  static func validation(_ rule: MutationValidator.Rule) -> LocalizedStringResource {
    switch rule {
    case .fingerprint:
      LocalizedStringResource("detail.validation.fingerprint", defaultValue: "This alert's identity is invalid", bundle: bundle,
                              comment: "Inline validation message for a write: This alert's identity is invalid.")
    case .silenceID:
      LocalizedStringResource("detail.validation.silenceID", defaultValue: "This silence's identity is invalid", bundle: bundle,
                              comment: "Inline validation message for a write: This silence's identity is invalid.")
    case .noteTooLong:
      LocalizedStringResource("detail.validation.noteTooLong", defaultValue: "Note must be at most 280 characters", bundle: bundle,
                              comment: "Inline validation message for a write: Note must be at most 280 characters.")
    case .noteControlCharacters:
      LocalizedStringResource("detail.validation.noteControlCharacters", defaultValue: "Note can't contain control characters", bundle: bundle,
                              comment: "Inline validation message for a write: Note can't contain control characters.")
    case .rationaleTooShort:
      LocalizedStringResource("detail.validation.rationaleTooShort", defaultValue: "Reason must be at least 10 characters", bundle: bundle,
                              comment: "Inline validation message for a write: Reason must be at least 10 characters.")
    case .rationaleTooLong:
      LocalizedStringResource("detail.validation.rationaleTooLong", defaultValue: "Reason must be at most 500 characters", bundle: bundle,
                              comment: "Inline validation message for a write: Reason must be at most 500 characters.")
    case .rationaleTooManyBytes:
      LocalizedStringResource("detail.validation.rationaleTooManyBytes", defaultValue: "Reason is too long", bundle: bundle,
                              comment: "Inline validation message for a write: Reason is too long.")
    case .rationaleControlCharacters:
      LocalizedStringResource("detail.validation.rationaleControlCharacters", defaultValue: "Reason can't contain control characters other than line breaks", bundle: bundle,
                              comment: "Inline validation message for a write: Reason can't contain control characters other than line breaks.")
    case .matchersCount:
      LocalizedStringResource("detail.validation.matchersCount", defaultValue: "Use 1–24 matchers", bundle: bundle,
                              comment: "Inline validation message for a write: Use 1–24 matchers.")
    case .matcherName:
      LocalizedStringResource("detail.validation.matcherName", defaultValue: "A label name isn't valid for a silence", bundle: bundle,
                              comment: "Inline validation message for a write: A label name isn't valid for a silence.")
    case .matcherValue:
      LocalizedStringResource("detail.validation.matcherValue", defaultValue: "A label value is empty or longer than 256 bytes", bundle: bundle,
                              comment: "Inline validation message for a write: A label value is empty or longer than 256 bytes.")
    case .alertnameRequired:
      LocalizedStringResource("detail.validation.alertnameRequired", defaultValue: "The alertname matcher is required", bundle: bundle,
                              comment: "Inline validation message for a write: The alertname matcher is required.")
    case .alertnameMismatch:
      LocalizedStringResource("detail.validation.alertnameMismatch", defaultValue: "The alertname matcher must match this alert", bundle: bundle,
                              comment: "Inline validation message for a write: The alertname matcher must match this alert.")
    case .duplicateMatcher:
      LocalizedStringResource("detail.validation.duplicateMatcher", defaultValue: "Each label can be used once", bundle: bundle,
                              comment: "Inline validation message for a write: Each label can be used once.")
    case .endsAtNotFuture:
      LocalizedStringResource("detail.validation.endsAtNotFuture", defaultValue: "The end time must be in the future", bundle: bundle,
                              comment: "Inline validation message for a write: The end time must be in the future.")
    case .endsAtTooFar:
      LocalizedStringResource("detail.validation.endsAtTooFar", defaultValue: "A silence can last at most 7 days", bundle: bundle,
                              comment: "Inline validation message for a write: A silence can last at most 7 days.")
    }
  }

  // MARK: Live Activity follow failures

  /// Copy for a failed follow. `server` is the nickname; nil or empty renders `writeServerFallback`.
  static func followFailure(_ failure: FollowFailure, server: String?) -> LocalizedStringResource {
    let server = (server?.isEmpty == false ? server : nil) ?? String(localized: writeServerFallback)
    return switch failure {
    case .activitiesDisabled:
      LocalizedStringResource("liveActivity.followFailure.activitiesDisabled", defaultValue: "Live Activities are off in Settings", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: Live Activities are turned off for Pulse in Settings.")
    case .systemLimit:
      LocalizedStringResource("liveActivity.followFailure.systemLimit", defaultValue: "iPhone is already showing as many Live Activities as it allows", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: iOS refused the Live Activity because its own limit is reached.")
    case .notForeground:
      LocalizedStringResource("liveActivity.followFailure.notForeground", defaultValue: "Open Pulse to follow this alert", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: A Live Activity can only start while Pulse is on screen.")
    case .systemError:
      LocalizedStringResource("liveActivity.followFailure.systemError", defaultValue: "Couldn't start the Live Activity", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: iOS failed to start the Live Activity for another reason.")
    case .noToken:
      LocalizedStringResource("liveActivity.followFailure.noToken", defaultValue: "iPhone didn't provide a Live Activity token in time", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: iOS gave no push token for the Live Activity.")
    case .notPushServer:
      LocalizedStringResource("liveActivity.followFailure.notPushServer", defaultValue: "Follow is available on the server notifications are paired with", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The server is not the one notifications are paired with, or the pairing is missing.")
    case .followLimit:
      LocalizedStringResource("liveActivity.followFailure.followLimit", defaultValue: "You can follow up to 3 alerts", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The server refused the follow: the device already follows the maximum number of alerts.")
    case .alertGone:
      LocalizedStringResource("liveActivity.followFailure.alertGone", defaultValue: "The alert is no longer active", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The server no longer has the alert in its latest cycle.")
    case .unpaired:
      LocalizedStringResource("liveActivity.followFailure.unpaired %@", defaultValue: "This iPhone is no longer paired with \(server)", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The server no longer accepts this device's pairing. The argument is the server nickname, or “the server” when it has none.")
    case .unavailable:
      LocalizedStringResource("liveActivity.followFailure.unavailable %@", defaultValue: "Live Activities are unavailable on \(server)", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The server no longer serves Live Activity follows. The argument is the server nickname, or “the server” when it has none.")
    case .unreachable:
      LocalizedStringResource("liveActivity.followFailure.unreachable %@", defaultValue: "Couldn't reach \(server)", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The follow request could not reach the server. The argument is the server nickname, or “the server” when it has none.")
    case .timedOut:
      LocalizedStringResource("liveActivity.followFailure.timedOut %@", defaultValue: "\(server) didn't answer in time", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The follow request timed out. The argument is the server nickname, or “the server” when it has none.")
    case .server:
      LocalizedStringResource("liveActivity.followFailure.server %@", defaultValue: "\(server) couldn't start following this alert", bundle: bundle,
                              comment: "Why following an alert as a Live Activity failed: The server refused the follow for another reason. The argument is the server nickname, or “the server” when it has none.")
    }
  }

  // MARK: Follow

  /// Follow
  static var followButton: LocalizedStringResource {
    LocalizedStringResource("liveActivity.follow.follow", defaultValue: "Follow",
                            bundle: bundle, comment: "Button on alert detail: follow the alert as a Live Activity.")
  }

  /// Following
  static var followFollowing: LocalizedStringResource {
    LocalizedStringResource("liveActivity.follow.following", defaultValue: "Following",
                            bundle: bundle, comment: "Label on alert detail: the alert is followed as a Live Activity.")
  }

  /// Unfollow
  static var followUnfollow: LocalizedStringResource {
    LocalizedStringResource("liveActivity.follow.unfollow", defaultValue: "Unfollow",
                            bundle: bundle, comment: "Button on alert detail: stop following the alert as a Live Activity.")
  }

  /// Starting…
  static var followStarting: LocalizedStringResource {
    LocalizedStringResource("liveActivity.follow.starting", defaultValue: "Starting…",
                            bundle: bundle, comment: "Shown while a Live Activity for the alert is being started.")
  }

  /// Stop following which alert?
  static var followPickerTitle: LocalizedStringResource {
    LocalizedStringResource("liveActivity.picker.title", defaultValue: "Stop following which alert?",
                            bundle: bundle, comment: "Title of the dialog shown when the follow limit is reached.")
  }

  /// You can follow up to 3 alerts.
  static var followPickerMessage: LocalizedStringResource {
    LocalizedStringResource("liveActivity.picker.message", defaultValue: "You can follow up to 3 alerts.",
                            bundle: bundle, comment: "Message of the dialog shown when the follow limit is reached.")
  }

  /// {name} · {target}
  static func followPickerRow(name: String, target: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.picker.row %@ %@", defaultValue: "\(name) · \(target)",
                            bundle: bundle, comment: "A followed alert in the stop-following dialog. The arguments are the alert name and its target.")
  }

  /// {name}
  static func followPickerRowName(_ name: String) -> LocalizedStringResource {
    LocalizedStringResource("liveActivity.picker.rowName %@", defaultValue: "\(name)",
                            bundle: bundle, comment: "A followed alert without a target in the stop-following dialog. The argument is the alert name.")
  }

  // MARK: Notification actions

  /// Acknowledge
  static var actionAcknowledge: LocalizedStringResource {
    LocalizedStringResource("notification.action.acknowledge", defaultValue: "Acknowledge",
                            bundle: bundle, comment: "Notification action button that acknowledges a firing alert.")
  }

  /// Silence 1 h / 4 h / 24 h. `.ack` has no silence title and falls back to the 1 h text (never shown).
  static func actionSilence(_ id: GlanceActionID) -> LocalizedStringResource {
    switch id {
    case .ack, .silence1h:
      LocalizedStringResource("notification.action.silence1h", defaultValue: "Silence 1 h",
                              bundle: bundle, comment: "Notification action that silences a firing alert for one hour.")
    case .silence4h:
      LocalizedStringResource("notification.action.silence4h", defaultValue: "Silence 4 h",
                              bundle: bundle, comment: "Notification action that silences a firing alert for four hours.")
    case .silence24h:
      LocalizedStringResource("notification.action.silence24h", defaultValue: "Silence 24 h",
                              bundle: bundle, comment: "Notification action that silences a firing alert for twenty-four hours.")
    }
  }

  /// Silence
  static var actionSilenceButton: LocalizedStringResource {
    LocalizedStringResource("notification.action.silenceButton", defaultValue: "Silence",
                            bundle: bundle, comment: "Send button of the reason field shown by a notification Silence action.")
  }

  /// Reason (10–500 characters)
  static var rationalePlaceholder: LocalizedStringResource {
    LocalizedStringResource("notification.action.rationalePlaceholder", defaultValue: "Reason (10–500 characters)",
                            bundle: bundle, comment: "Placeholder of the reason field shown by a notification Silence action.")
  }

  // MARK: Notification action notices

  /// "Acknowledge — {alert}" / "Silence 1 h — {alert}": the title of a failure notice.
  static func noticeTitle(_ action: GlanceActionID, alert: String) -> LocalizedStringResource {
    switch action {
    case .ack:
      LocalizedStringResource("notification.notice.title.ack %@", defaultValue: "Acknowledge — \(alert)",
                              bundle: bundle, comment: "Title of a notice reporting that a notification Acknowledge action failed. The argument is the alert name.")
    case .silence1h:
      LocalizedStringResource("notification.notice.title.silence1h %@", defaultValue: "Silence 1 h — \(alert)",
                              bundle: bundle, comment: "Title of a notice reporting that a notification Silence 1 h action failed. The argument is the alert name.")
    case .silence4h:
      LocalizedStringResource("notification.notice.title.silence4h %@", defaultValue: "Silence 4 h — \(alert)",
                              bundle: bundle, comment: "Title of a notice reporting that a notification Silence 4 h action failed. The argument is the alert name.")
    case .silence24h:
      LocalizedStringResource("notification.notice.title.silence24h %@", defaultValue: "Silence 24 h — \(alert)",
                              bundle: bundle, comment: "Title of a notice reporting that a notification Silence 24 h action failed. The argument is the alert name.")
    }
  }

  /// an alert
  static var noticeAlertFallback: LocalizedStringResource {
    LocalizedStringResource("notification.notice.alertFallback", defaultValue: "an alert",
                            bundle: bundle, comment: "Stands in for the alert name in a notice title when the notification carried none.")
  }

  /// the server
  static var noticeServerFallback: LocalizedStringResource {
    LocalizedStringResource("notification.notice.serverFallback", defaultValue: "the server",
                            bundle: bundle, comment: "Stands in for a server nickname in a notice when the server has none.")
  }

  /// Acknowledged by you
  static var appliedAcknowledged: LocalizedStringResource {
    LocalizedStringResource("notification.notice.appliedAcknowledged", defaultValue: "Acknowledged by you",
                            bundle: bundle, comment: "Body of a notification after its Acknowledge action was applied.")
  }

  /// Silenced until {time}
  static func appliedSilenced(until time: String) -> LocalizedStringResource {
    LocalizedStringResource("notification.notice.appliedSilenced %@", defaultValue: "Silenced until \(time)",
                            bundle: bundle, comment: "Body of a notification after its Silence action was applied. The argument is when the silence ends.")
  }

  /// Pulse was still starting, so nothing was sent. Open the alert to try again.
  static var reasonNotReady: LocalizedStringResource {
    LocalizedStringResource("notification.notice.reasonNotReady", defaultValue: "Pulse was still starting, so nothing was sent. Open the alert to try again.",
                            bundle: bundle, comment: "Why a notification action failed: the app had not finished starting.")
  }

  /// This notification was invalid, so nothing was sent.
  static var reasonInvalidNotification: LocalizedStringResource {
    LocalizedStringResource("notification.notice.reasonInvalidNotification", defaultValue: "This notification was invalid, so nothing was sent.",
                            bundle: bundle, comment: "Why a notification action failed: the notification's alert details were not valid.")
  }

  /// Open the alert to silence it
  static var reasonNoScope: LocalizedStringResource {
    LocalizedStringResource("notification.notice.reasonNoScope", defaultValue: "Open the alert to silence it",
                            bundle: bundle, comment: "Why a notification Silence action failed: the notification did not say what to silence.")
  }

  // MARK: Diagnostics

  /// Writes and widgets
  static var diagHeader: LocalizedStringResource {
    LocalizedStringResource("diag.glance.header", defaultValue: "Writes and widgets",
                            bundle: bundle, comment: "Diagnostics: heading of the group about phone writes, Live Activities and widgets.")
  }

  /// Not checked yet
  static var diagNotCheckedYet: LocalizedStringResource {
    LocalizedStringResource("diag.glance.notCheckedYet", defaultValue: "Not checked yet",
                            bundle: bundle, comment: "Diagnostics: no write hint has been received for this server yet.")
  }

  /// Removed server
  static var diagRemovedServer: LocalizedStringResource {
    LocalizedStringResource("diag.glance.removedServer", defaultValue: "Removed server",
                            bundle: bundle, comment: "Diagnostics: stands in for a server that is no longer saved.")
  }

  /// No server
  static var diagNoServer: LocalizedStringResource {
    LocalizedStringResource("diag.glance.noServer", defaultValue: "No server",
                            bundle: bundle, comment: "Diagnostics: a widget configuration that resolved to no server.")
  }

  /// Active server
  static var diagActiveServer: LocalizedStringResource {
    LocalizedStringResource("diag.glance.activeServer", defaultValue: "Active server",
                            bundle: bundle, comment: "Diagnostics: a widget configured to show whichever server is active.")
  }

  /// Widget records couldn't be read
  static var diagWidgetsProblem: LocalizedStringResource {
    LocalizedStringResource("diag.glance.widgetsProblem", defaultValue: "Widget records couldn't be read",
                            bundle: bundle, comment: "Diagnostics: widget refresh records could not be read.")
  }

  /// None
  static var diagNone: LocalizedStringResource {
    LocalizedStringResource("diag.glance.none", defaultValue: "None",
                            bundle: bundle, comment: "Diagnostics: no write has finished yet.")
  }

  /// Acknowledge: available
  static var diagAckAvailable: LocalizedStringResource {
    LocalizedStringResource("diag.glance.ackAvailable", defaultValue: "Acknowledge: available",
                            bundle: bundle, comment: "Diagnostics: acknowledging is available on this server.")
  }

  /// Acknowledge: unavailable
  static var diagAckUnavailable: LocalizedStringResource {
    LocalizedStringResource("diag.glance.ackUnavailable", defaultValue: "Acknowledge: unavailable",
                            bundle: bundle, comment: "Diagnostics: acknowledging is unavailable on this server.")
  }

  /// Silence: available
  static var diagSilenceAvailable: LocalizedStringResource {
    LocalizedStringResource("diag.glance.silenceAvailable", defaultValue: "Silence: available",
                            bundle: bundle, comment: "Diagnostics: silencing is available on this server.")
  }

  /// Silence: unavailable
  static var diagSilenceUnavailable: LocalizedStringResource {
    LocalizedStringResource("diag.glance.silenceUnavailable", defaultValue: "Silence: unavailable",
                            bundle: bundle, comment: "Diagnostics: silencing is unavailable on this server.")
  }

  /// Checked {time}
  static func diagChecked(_ time: String) -> LocalizedStringResource {
    LocalizedStringResource("diag.glance.checked %@", defaultValue: "Checked \(time)",
                            bundle: bundle, comment: "Diagnostics: when the write hint was last received. The argument is a date and time.")
  }

  /// Acknowledge
  static var diagKindAck: LocalizedStringResource {
    LocalizedStringResource("diag.glance.kind.ack", defaultValue: "Acknowledge",
                            bundle: bundle, comment: "Diagnostics: the kind of the last write.")
  }

  /// Remove acknowledgement
  static var diagKindRemoveAck: LocalizedStringResource {
    LocalizedStringResource("diag.glance.kind.removeAck", defaultValue: "Remove acknowledgement",
                            bundle: bundle, comment: "Diagnostics: the kind of the last write.")
  }

  /// Silence
  static var diagKindSilence: LocalizedStringResource {
    LocalizedStringResource("diag.glance.kind.silence", defaultValue: "Silence",
                            bundle: bundle, comment: "Diagnostics: the kind of the last write.")
  }

  /// Expire silence
  static var diagKindExpireSilence: LocalizedStringResource {
    LocalizedStringResource("diag.glance.kind.expireSilence", defaultValue: "Expire silence",
                            bundle: bundle, comment: "Diagnostics: the kind of the last write.")
  }

  /// Applied
  static var diagOutcomeApplied: LocalizedStringResource {
    LocalizedStringResource("diag.glance.outcome.applied", defaultValue: "Applied",
                            bundle: bundle, comment: "Diagnostics: the last write was applied by the server.")
  }

  /// Already in progress
  static var diagOutcomeInFlight: LocalizedStringResource {
    LocalizedStringResource("diag.glance.outcome.alreadyInFlight", defaultValue: "Already in progress",
                            bundle: bundle, comment: "Diagnostics: the last write was not sent because the same write was in progress.")
  }

  /// Current
  static var diagStateCurrent: LocalizedStringResource {
    LocalizedStringResource("diag.glance.state.current", defaultValue: "Current",
                            bundle: bundle, comment: "Diagnostics: the widget showed current data.")
  }

  /// {kind} on {fingerprint} · {server} · {outcome} · {time}
  static func diagLastWrite(_ kind: String, _ fingerprint: String, _ server: String, _ outcome: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("diag.glance.lastWrite %@ %@ %@ %@ %@", defaultValue: "\(kind) on \(fingerprint) · \(server) · \(outcome) · \(time)",
                            bundle: bundle, comment: "Diagnostics: the last write. The arguments are the write kind, the alert fingerprint, the server, the outcome and the time.")
  }

  /// {fingerprint} · {server} · updated {time}
  static func diagFollowUpdated(_ fingerprint: String, _ server: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("diag.glance.follow.updated %@ %@ %@", defaultValue: "\(fingerprint) · \(server) · updated \(time)",
                            bundle: bundle, comment: "Diagnostics: a followed alert. The arguments are the fingerprint, the server and the time of the last update.")
  }

  /// {fingerprint} · {server} · no update yet
  static func diagFollowNoUpdate(_ fingerprint: String, _ server: String) -> LocalizedStringResource {
    LocalizedStringResource("diag.glance.follow.noUpdate %@ %@", defaultValue: "\(fingerprint) · \(server) · no update yet",
                            bundle: bundle, comment: "Diagnostics: a followed alert that has not been updated yet. The arguments are the fingerprint and the server.")
  }

  /// {kind} · {server} · {state} · refreshed {time}
  static func diagWidget(_ kind: String, _ server: String, _ state: String, _ time: String) -> LocalizedStringResource {
    LocalizedStringResource("diag.glance.widget %@ %@ %@ %@", defaultValue: "\(kind) · \(server) · \(state) · refreshed \(time)",
                            bundle: bundle, comment: "Diagnostics: a widget configuration. The arguments are the widget name, the server, what it showed and when it refreshed.")
  }

  /// The server doesn't recognise this iPhone's pairing
  static var diagDenialDeviceUnrecognised: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.deviceUnrecognised", defaultValue: "The server doesn't recognise this iPhone's pairing",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// The server doesn't identify people, so phone writes are off
  static var diagDenialAuthModeNone: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.authModeNone", defaultValue: "The server doesn't identify people, so phone writes are off",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// The server couldn't identify you from this iPhone
  static var diagDenialNoTrustedIdentity: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.noTrustedIdentity", defaultValue: "The server couldn't identify you from this iPhone",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// Notifications are not set up on the server
  static var diagDenialPushInactive: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.pushInactive", defaultValue: "Notifications are not set up on the server",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// Writes are unavailable on the server right now
  static var diagDenialWritePathDegraded: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.writePathDegraded", defaultValue: "Writes are unavailable on the server right now",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// The server doesn't offer writes
  static var diagDenialCapabilityFalse: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.capabilityFalse", defaultValue: "The server doesn't offer writes",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// The server didn't receive this iPhone's pairing; check that the proxy forwards X-Pulse-Device
  static var diagDenialCredentialNotReceived: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.credentialNotReceived", defaultValue: "The server didn't receive this iPhone's pairing; check that the proxy forwards X-Pulse-Device",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable. X-Pulse-Device is a header name; do not translate it.")
  }

  /// The server didn't receive this iPhone's pairing — the proxy may not forward X-Pulse-Device
  static var diagDenialCrossOrigin: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.crossOrigin", defaultValue: "The server didn't receive this iPhone's pairing — the proxy may not forward X-Pulse-Device",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable. X-Pulse-Device is a header name; do not translate it.")
  }

  /// The proxy in front of the server refused this iPhone
  static var diagDenialProxyRefused: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.proxyRefused", defaultValue: "The proxy in front of the server refused this iPhone",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// This server doesn't support phone writes
  static var diagDenialUnsupported: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.unsupported", defaultValue: "This server doesn't support phone writes",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// Writes are available on the server notifications are paired with
  static var diagDenialNotPushServer: LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.notPushServer", defaultValue: "Writes are available on the server notifications are paired with",
                            bundle: bundle, comment: "Diagnostics: why writes are unavailable.")
  }

  /// Last write was refused ({reason})
  static func diagDenialRefused(_ reason: String) -> LocalizedStringResource {
    LocalizedStringResource("diag.glance.denial.refused %@", defaultValue: "Last write was refused (\(reason))",
                            bundle: bundle, comment: "Diagnostics: the server refused the last write. The argument is the refusal reason code.")
  }
}
