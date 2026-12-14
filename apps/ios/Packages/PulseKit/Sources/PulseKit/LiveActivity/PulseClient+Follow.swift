import Foundation

extension PulseClient {
  /// `PUT /api/push/device/follows/{fingerprint}`: asks the server to push Live Activity updates for the alert to
  /// `activityToken`. Idempotent on the server; one attempt here, no retry.
  ///
  /// - Parameter startedAt: When the activity started; sent as UTC ISO 8601 with fractional seconds.
  /// - Throws: `.server(400, INVALID_REQUEST, reason: "invalid-body")`, synthesised without sending, when the
  ///   fingerprint is not a wire id or the token is not lower-case hex of 64…200 characters; otherwise as
  ///   `putDevice`. `FollowRefusal(error)` classifies the failure.
  public func follow(fingerprint: String, activityToken: String, startedAt: Date,
                     credential: DeviceCredential) async throws(PulseError) -> FollowResult {
    guard MutationLimits.isWireID(fingerprint), LiveActivityLimits.isActivityToken(activityToken) else {
      throw rejectInvalidInput(.follow)
    }
    let stamp = Date.ISO8601FormatStyle(includingFractionalSeconds: true).format(startedAt)
    let body = try requestBody(FollowBody(activityToken: activityToken, startedAt: stamp), operation: .follow)
    return try await perform(.follow(fingerprint: fingerprint, body: body, credential: credential),
                             as: FollowResult.self).value
  }

  /// `DELETE /api/push/device/follows/{fingerprint}`. Succeeds only on 204.
  ///
  /// - Throws: The synthesised 400 for a fingerprint that is not a wire id; otherwise as `deleteDevice`.
  public func unfollow(fingerprint: String, credential: DeviceCredential) async throws(PulseError) {
    guard MutationLimits.isWireID(fingerprint) else { throw rejectInvalidInput(.unfollow) }
    try await performNoContent(.unfollow(fingerprint: fingerprint, credential: credential))
  }
}
