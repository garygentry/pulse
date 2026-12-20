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
}
