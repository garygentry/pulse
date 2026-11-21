import ConnectionStore
import Foundation
import PulseKit

/// Onboarding's resource bundle, for code and for tests (`@testable import Onboarding`).
enum OnboardingResources {
  /// `Bundle.module` of Onboarding.
  static var bundle: Bundle { .module }
  /// Bundle description for `LocalizedStringResource`s that cross module boundaries.
  static var strings: LocalizedStringResource.BundleDescription { .atURL(Bundle.module.bundleURL) }
}

/// A localised cause-and-fix message. Built only by `RejectionMessages`.
public struct RejectionMessage: Sendable, Hashable, Identifiable {
  /// Stable identifier, e.g. `"link.notHTTPS"`, `"address.loopback"`. Used as the accessibility identifier suffix
  /// (`rejection.<id>`) so UI tests assert on it, never on English text.
  public let id: String
  /// What is wrong.
  public let cause: LocalizedStringResource
  /// What to do about it.
  public let fix: LocalizedStringResource

  init(id: String, cause: LocalizedStringResource, fix: LocalizedStringResource) {
    self.id = id
    self.cause = cause
    self.fix = fix
  }

  // `LocalizedStringResource` is Equatable but not Hashable, so both are written by hand.
  public static func == (lhs: RejectionMessage, rhs: RejectionMessage) -> Bool {
    lhs.id == rhs.id && lhs.cause == rhs.cause && lhs.fix == rhs.fix
  }

  public func hash(into hasher: inout Hasher) {
    hasher.combine(id)
    hasher.combine(cause.key)
    hasher.combine(fix.key)
  }
}

/// The complete mapping from every refusal, rejection and add failure to a message. Every `switch` is exhaustive
/// with no `default`, so a new case fails to compile until it has a message.
public enum RejectionMessages {
  /// A connect-link rejection. `context` changes only `.wrongScheme`: a scanned code gets "not a Pulse connect
  /// code"; typed or opened links get "not a Pulse connect link".
  public static func message(for rejection: LinkRejection, context: AddOrigin) -> RejectionMessage {
    switch rejection {
    case .wrongScheme:
      switch context {
      case .scan: linkWrongSchemeScan
      case .manualEntry, .external: linkWrongScheme
      }
    case .unsupportedVersion: linkUnsupportedVersion
    case .missingURL: linkMissingURL
    case .malformedURL: linkMalformedURL
    case .notHTTPS: linkNotHTTPS
    }
  }

  /// A bare-address refusal from manual entry.
  public static func message(for refusal: BaseRefusal) -> RejectionMessage {
    switch refusal {
    case .unparseable: addressUnparseable
    case .credentials: addressCredentials
    case .notHTTPS: addressNotHTTPS
    case .loopback: addressLoopback
    }
  }

  /// A handshake failure during add, for the save-anyway sheet.
  public static func message(for failure: AddFailure) -> RejectionMessage {
    switch failure {
    case .unreachable: failureUnreachable
    case .certificateNotTrusted: failureCertificate
    case .nonPulse: failureNonPulse
    case .serverUnhealthy(let reason):
      switch reason {
      case .api(let code, _) where code == APIErrorCode.notReady.rawValue: failureNotReady
      case .api: failureUnhealthy
      case .bundle: failureBundle
      case .decoding: failureDecoding
      case .nonPulse: failureNonPulseReason
      }
    }
  }

  /// A failed Keychain save. The error itself is never shown.
  public static func saveFailed() -> RejectionMessage { saveFailedMessage }

  // MARK: Messages
  //
  // Each member is a direct initialiser call with literal keys and default values, so string extraction finds
  // every key in `Localizable.xcstrings`.

  static var linkWrongSchemeScan: RejectionMessage {
    RejectionMessage(
      id: "link.wrongScheme.scan",
      cause: LocalizedStringResource("onboarding.link.wrongScheme.scan.cause", defaultValue: "This isn't a Pulse connect code.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.link.wrongScheme.scan.fix", defaultValue: "Scan the code on your Pulse server's Connect screen.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var linkWrongScheme: RejectionMessage {
    RejectionMessage(
      id: "link.wrongScheme",
      cause: LocalizedStringResource("onboarding.link.wrongScheme.cause", defaultValue: "This isn't a Pulse connect link.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.link.wrongScheme.fix", defaultValue: "A connect link starts with pulse://connect. Copy it again from your Pulse server's Connect screen, or enter the server's address.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var linkUnsupportedVersion: RejectionMessage {
    RejectionMessage(
      id: "link.unsupportedVersion",
      cause: LocalizedStringResource("onboarding.link.unsupportedVersion.cause", defaultValue: "This connect code uses a format this version of Pulse doesn't support.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.link.unsupportedVersion.fix", defaultValue: "Update Pulse, or make a new code on your server's Connect screen.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var linkMissingURL: RejectionMessage {
    RejectionMessage(
      id: "link.missingURL",
      cause: LocalizedStringResource("onboarding.link.missingURL.cause", defaultValue: "This connect code doesn't include a server address.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.link.missingURL.fix", defaultValue: "Make a new code on your server's Connect screen, or enter the server's address.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var linkMalformedURL: RejectionMessage {
    RejectionMessage(
      id: "link.malformedURL",
      cause: LocalizedStringResource("onboarding.link.malformedURL.cause", defaultValue: "The server address in this connect code can't be used. It may be malformed, include a user name or password, or point at this iPhone.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.link.malformedURL.fix", defaultValue: "Make a new code on your server's Connect screen, or enter the server's address.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var linkNotHTTPS: RejectionMessage {
    RejectionMessage(
      id: "link.notHTTPS",
      cause: LocalizedStringResource("onboarding.link.notHTTPS.cause", defaultValue: "The server address in this connect code doesn't use HTTPS.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.link.notHTTPS.fix", defaultValue: "Pulse connects only over HTTPS. Serve Pulse over HTTPS, then make a new code.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var addressUnparseable: RejectionMessage {
    RejectionMessage(
      id: "address.unparseable",
      cause: LocalizedStringResource("onboarding.address.unparseable.cause", defaultValue: "That doesn't look like a server address.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.address.unparseable.fix", defaultValue: "Enter an address such as pulse.example.com or https://pulse.example.com.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var addressCredentials: RejectionMessage {
    RejectionMessage(
      id: "address.credentials",
      cause: LocalizedStringResource("onboarding.address.credentials.cause", defaultValue: "The address includes a user name or password.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.address.credentials.fix", defaultValue: "Remove the part before the @. Pulse doesn't send credentials to the server.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var addressNotHTTPS: RejectionMessage {
    RejectionMessage(
      id: "address.notHTTPS",
      cause: LocalizedStringResource("onboarding.address.notHTTPS.cause", defaultValue: "The address doesn't use HTTPS.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.address.notHTTPS.fix", defaultValue: "Pulse connects only over HTTPS. Use https://, or leave the scheme out.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var addressLoopback: RejectionMessage {
    RejectionMessage(
      id: "address.loopback",
      cause: LocalizedStringResource("onboarding.address.loopback.cause", defaultValue: "That address points at this iPhone, not at a Pulse server.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.address.loopback.fix", defaultValue: "Enter the server's address on your network, such as pulse.example.com. localhost and loopback addresses can't be used.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureUnreachable: RejectionMessage {
    RejectionMessage(
      id: "failure.unreachable",
      cause: LocalizedStringResource("onboarding.failure.unreachable.cause", defaultValue: "Pulse couldn't reach the server.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.unreachable.fix", defaultValue: "If it's on a private network you're not on right now, save it anyway and Pulse will connect when you're back.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureCertificate: RejectionMessage {
    RejectionMessage(
      id: "failure.certificate",
      cause: LocalizedStringResource("onboarding.failure.certificate.cause", defaultValue: "This iPhone doesn't trust the server's certificate.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.certificate.fix", defaultValue: "Pulse never bypasses certificates. Give the server a certificate this iPhone trusts. You can save it anyway and fix it later.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureNonPulse: RejectionMessage {
    RejectionMessage(
      id: "failure.nonPulse",
      cause: LocalizedStringResource("onboarding.failure.nonPulse.cause", defaultValue: "The server responded with an authentication or non-Pulse page.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.nonPulse.fix", defaultValue: "Check that the address points at Pulse itself, not a sign-in page or another app.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureNotReady: RejectionMessage {
    RejectionMessage(
      id: "failure.notReady",
      cause: LocalizedStringResource("onboarding.failure.notReady.cause", defaultValue: "The server is starting.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.notReady.fix", defaultValue: "Save it anyway and Pulse will connect when it's ready.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureUnhealthy: RejectionMessage {
    RejectionMessage(
      id: "failure.unhealthy",
      cause: LocalizedStringResource("onboarding.failure.unhealthy.cause", defaultValue: "The server answered but reported a problem.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.unhealthy.fix", defaultValue: "Save it anyway to see its state, or fix the server and try again.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureBundle: RejectionMessage {
    RejectionMessage(
      id: "failure.bundle",
      cause: LocalizedStringResource("onboarding.failure.bundle.cause", defaultValue: "The server answered, but its estate bundle failed to load.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.bundle.fix", defaultValue: "Save it anyway to see its state, or fix the bundle on the server.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureDecoding: RejectionMessage {
    RejectionMessage(
      id: "failure.decoding",
      cause: LocalizedStringResource("onboarding.failure.decoding.cause", defaultValue: "The server's response couldn't be read.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.decoding.fix", defaultValue: "The server may run a different Pulse version. Save it anyway, or check the server.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var failureNonPulseReason: RejectionMessage {
    RejectionMessage(
      id: "failure.nonPulseReason",
      cause: LocalizedStringResource("onboarding.failure.nonPulseReason.cause", defaultValue: "The server responded with an authentication or non-Pulse page.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.failure.nonPulseReason.fix", defaultValue: "Check that the address points at Pulse itself, not a sign-in page or another app.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
  static var saveFailedMessage: RejectionMessage {
    RejectionMessage(
      id: "save.failed",
      cause: LocalizedStringResource("onboarding.save.failed.cause", defaultValue: "Pulse couldn't save the server.",
                                     bundle: OnboardingResources.strings, comment: "Rejection cause: what is wrong."),
      fix: LocalizedStringResource("onboarding.save.failed.fix", defaultValue: "Try again. If it keeps happening, restart Pulse.",
                                   bundle: OnboardingResources.strings, comment: "Rejection fix: what to do about it."))
  }
}
