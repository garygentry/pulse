/// `mutation-reason`: every `MutationRefusal.details.reason`. Open; an unknown value is treated as `.internal`.
public enum MutationRefusalReason: String, ContractFallback {
  case untrustedIdentity = "untrusted-identity", crossOrigin = "cross-origin", capabilityFalse = "capability-false"
  case writePathDegraded = "write-path-degraded", invalidBody = "invalid-body", bodyTooLarge = "body-too-large"
  case missingIdempotencyKey = "missing-idempotency-key", idempotencyConflict = "idempotency-conflict"
  case auditUnavailable = "audit-unavailable", alertNotFiring = "alert-not-firing", silenceGone = "silence-gone"
  case entityNotFound = "entity-not-found", staleProposal = "stale-proposal"
  case writeFailed = "write-failed", `internal` = "internal"
  case deviceUnauthorized = "device-unauthorized", clientNotPermitted = "client-not-permitted"
  case upstreamTimeout = "upstream-timeout", upstreamTransport = "upstream-transport"
  case upstreamUpstreamStatus = "upstream-upstream-status", upstreamMalformedJSON = "upstream-malformed-json"
  case upstreamInvalidShape = "upstream-invalid-shape", upstreamIncompatible = "upstream-incompatible"
  case upstreamOverflow = "upstream-overflow", upstreamDisabled = "upstream-disabled"
  public static let contractFallback: Self = .internal
}

extension MutationRefusalReason {
  /// The server's `details.reason` for a classified `.server` error, read through `OpenEnum`.
  /// - `.server` with a reason: that reason. An unknown string resolves to `.internal` (`contractFallback`).
  /// - `.server` with no reason (an older server, a 404/405 on a missing route, a 413 from the push path): `.internal`.
  /// - Any other case (`.nonPulse`, `.timeout`, `.unreachable`, …): nil; the caller maps those itself.
  public init?(_ error: PulseError) {
    guard case .server(_, _, _, _, let reason) = error else { return nil }
    self = reason.map { OpenEnum<MutationRefusalReason>(rawValue: $0).resolved } ?? .contractFallback
  }
}
