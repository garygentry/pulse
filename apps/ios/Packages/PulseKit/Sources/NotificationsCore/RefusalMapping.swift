import Foundation
import PulseKit

/// The result of one redemption attempt. Each has a cause and next-step string pair in the Notifications module's
/// strings. The pairing token is discarded in every case.
public enum RedeemOutcome: Sendable, Equatable {
  case redeemed
  /// 403 `PAIRING_REFUSED`: invalid, expired or used, one uniform message.
  case tokenRefused
  /// 409 `DEVICE_CAP_REACHED`.
  case capReached
  /// 429 `RATE_LIMITED`; all outstanding links were invalidated.
  case rateLimited
  /// 503 `PUSH_UNAVAILABLE`.
  case pushUnavailable
  /// 405 `METHOD_NOT_ALLOWED`, or the handshake lacks the `push` capability.
  case notSetUp
  /// No route.
  case unreachable
  /// Timed out or cancelled: the server may have recorded the phone anyway (orphan-entry hint).
  case timedOut
  /// Any other error, including 400, 413, 500 and decoding.
  case serverError
  /// The credential could not be saved (Keychain).
  case storageFailed
}

/// The result of one `PUT` or `DELETE` on the device route.
public enum RegistrationOutcome: Sendable, Equatable {
  /// 200 for PUT, 204 for DELETE.
  case ok
  /// 401 `UNAUTHORIZED` with an envelope: the device was revoked.
  case revoked
  /// 405 `METHOD_NOT_ALLOWED`: treated as the capability being lost.
  case capabilityLost
  /// 503, 5xx, unreachable, timeout, decoding: keep the credential, retry at the next trigger.
  case transient(RegistrationErrorCode)
}

/// A secret-free summary of why a registration attempt failed. Stored with the pairing and shown in Diagnostics.
/// Server `message` text is never kept.
public enum RegistrationErrorCode: String, Codable, Sendable, Equatable {
  /// No route.
  case unreachable
  /// The request bound elapsed or was cancelled.
  case timeout
  /// 503 `PUSH_UNAVAILABLE`.
  case pushUnavailable
  /// Another server error.
  case serverError
  /// A 2xx body that failed to decode.
  case decoding
  /// TLS trust failed.
  case certificateUntrusted
  /// A non-Pulse response.
  case nonPulse
  /// No APNs token in time, or APNs registration failed. Recorded by the controller, never by the mapping.
  case apnsUnavailable
  /// A Keychain write failed. Recorded by the controller, never by the mapping.
  case storage
}

/// Maps push-route errors to outcomes. Server errors are matched by **code**, never by HTTP status, so a proxy that
/// rewrites a status cannot, for example, cause a credential deletion.
public enum RefusalMapping {
  /// One outcome per redemption refusal. Never returns `.redeemed` or `.storageFailed`: the controller produces those.
  /// A cancellation maps to `.timedOut`, because whether the server recorded the phone is unknown.
  public static func redeemOutcome(_ error: PulseError) -> RedeemOutcome {
    switch error {
    case .server(_, let code, _, _, _):
      switch code.known {
      case .pairingRefused?: return .tokenRefused
      case .deviceCapReached?: return .capReached
      case .rateLimited?: return .rateLimited
      case .pushUnavailable?: return .pushUnavailable
      case .methodNotAllowed?: return .notSetUp
      default: return .serverError
      }
    case .unreachable:
      return .unreachable
    case .timeout, .cancelled:
      return .timedOut
    case .certificateUntrusted, .nonPulse, .notReady, .bundle, .decoding, .incompatible:
      return .serverError
    }
  }

  /// For `putDevice` and `deleteDevice`. Only a Pulse envelope with `UNAUTHORIZED` means revoked: a bare 401 from a
  /// proxy (`.nonPulse(.unauthorized)`) is transient. Never returns `.apnsUnavailable` or `.storage`.
  public static func registrationOutcome(_ error: PulseError) -> RegistrationOutcome {
    switch error {
    case .server(_, let code, _, _, _):
      switch code.known {
      case .unauthorized?: return .revoked
      case .methodNotAllowed?: return .capabilityLost
      case .pushUnavailable?: return .transient(.pushUnavailable)
      default: return .transient(.serverError)
      }
    case .unreachable: return .transient(.unreachable)
    case .timeout, .cancelled: return .transient(.timeout)
    case .certificateUntrusted: return .transient(.certificateUntrusted)
    case .nonPulse: return .transient(.nonPulse)
    case .decoding: return .transient(.decoding)
    case .notReady, .bundle, .incompatible: return .transient(.serverError)
    }
  }

  /// Whether a `DELETE` left the server without this device: 204, or 401 (already gone). Anything else means the old
  /// server may keep sending, so the caller records a warning.
  public static func unregisterSucceeded(_ outcome: RegistrationOutcome) -> Bool {
    switch outcome {
    case .ok, .revoked: true
    case .capabilityLost, .transient: false
    }
  }
}
