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
