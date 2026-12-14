// `PUT /api/push/device/follows/:fingerprint` (contract 1.2).

/// The follow request body.
public struct FollowBody: Codable, Sendable, Equatable {
  /// ActivityKit push token, `LiveActivityLimits.tokenMinChars...tokenMaxChars` hex characters.
  public let activityToken: String
  /// When the activity started on the phone.
  public let startedAt: WireTimestamp

  public init(activityToken: String, startedAt: WireTimestamp) {
    self.activityToken = activityToken
    self.startedAt = startedAt
  }
}

/// The follow result.
public struct FollowResult: Codable, Sendable, Equatable {
  /// The followed fingerprint.
  public let fingerprint: String
  /// When the server ends the activity (`startedAt` + `LiveActivityLimits.maxLifetime`).
  public let endsAt: WireTimestamp

  public init(fingerprint: String, endsAt: WireTimestamp) {
    self.fingerprint = fingerprint
    self.endsAt = endsAt
  }
}

/// A classified follow / unfollow failure, for the Live Activity controller. Derived from `PulseError`.
public enum FollowRefusal: Sendable, Equatable {
  /// 409 `follow-limit`: the device already follows `LiveActivityLimits.maxFollowsPerDevice` alerts.
  case limitReached
  /// 404 `alert-not-found`: the fingerprint is not in the server's latest cycle.
  case alertNotFound
  /// 401 envelope: the credential is revoked or unknown.
  case unauthorized
  /// 405 `METHOD_NOT_ALLOWED` or 503 `PUSH_UNAVAILABLE`: the server no longer serves follows.
  case unavailable
  /// 400, 413, other 4xx/5xx, decoding, non-Pulse.
  case rejected
  /// Unreachable, timeout, TLS, cancelled.
  case transport

  /// Classifies by `reason` first, then by `code`; never by message.
  public init(_ error: PulseError) {
    switch error {
    case .server(_, let code, _, _, let reason):
      switch (reason, code.known) {
      case ("follow-limit"?, _): self = .limitReached
      case ("alert-not-found"?, _): self = .alertNotFound
      case (_, .unauthorized?): self = .unauthorized
      case (_, .methodNotAllowed?), (_, .pushUnavailable?): self = .unavailable
      default: self = .rejected
      }
    case .unreachable, .timeout, .certificateUntrusted, .cancelled: self = .transport
    case .nonPulse, .notReady, .bundle, .decoding, .incompatible: self = .rejected
    }
  }
}
