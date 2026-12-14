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
