// packages/web-data/src/wire/mutations.ts — browser-safe wire types of the four phone mutation operations
// (acknowledge, remove acknowledgement, create silence, expire silence; contract 1.2). Type-only imports; the only
// runtime value is the frozen `MUTATION_REASONS` literal. apps/web/src/shared/mutations.ts re-exports these types
// and keeps its own runtime constants.

import type { SourceErrorKind } from "../sources/types.js";
import type { ApiErrorCode } from "./common.js";

/** One exact-equality matcher; the server sets isRegex:false, isEqual:true. */
export interface SilenceMatcherInput {
  /** Label name. */ readonly name: string;
  /** Exact label value to match. */ readonly value: string;
}

/** `POST /api/mutations/acks` body. */
export interface SetAckBody {
  /** Fingerprint of the firing alert to acknowledge. */ readonly fingerprint: string;
  /** Optional note (≤ `CONTRACT_LIMITS.mutation.noteMaxChars`). */ readonly note?: string;
}
/** 200 result; `at` is the stored ack time (the client pending predicate compares it). */
export interface SetAckResult {
  /** Acknowledged alert fingerprint. */ readonly fingerprint: string;
  /** Stored ack time, ISO-8601 UTC. */ readonly at: string;
}

/** `POST /api/mutations/acks/remove` body. */
export interface RemoveAckBody {
  /** Fingerprint whose ack is removed. */ readonly fingerprint: string;
}
/** 200 result; `removed:false` when no ack existed (idempotent). */
export interface RemoveAckResult {
  /** Fingerprint the remove applied to. */ readonly fingerprint: string;
  /** Whether an ack existed and was removed. */ readonly removed: boolean;
}

/** `POST /api/mutations/silences` body. */
export interface CreateSilenceBody {
  /** Fingerprint of the source alert (audit target; matched-count recompute). */
  readonly fingerprint: string;
  /** 1–24 matchers; `alertname` MUST be present. */
  readonly matchers: readonly SilenceMatcherInput[];
  /** ISO-8601 UTC; now < endsAt ≤ now + `CONTRACT_LIMITS.mutation.silenceMaxDurationMs`. */
  readonly endsAt: string;
  /** 10–500 chars after trim; `"[pulse] " + rationale` ≤ 512 UTF-8 bytes; no control chars except \n. */
  readonly rationale: string;
}
/** 201 result. */
export interface CreateSilenceResult {
  /** Alertmanager silence id. */ readonly silenceId: string;
  /** Effective end time, ISO-8601 UTC. */ readonly endsAt: string;
}

/** `POST /api/mutations/silences/expire` body. */
export interface ExpireSilenceBody {
  /** Silence to expire (≤ `CONTRACT_LIMITS.mutation.idMaxBytes`). */ readonly silenceId: string;
  /** Optional rationale (audited only). */ readonly rationale?: string;
}
/** 200 result. */
export interface ExpireSilenceResult {
  /** The expired silence id. */ readonly silenceId: string;
}

/** Upstream failure reasons, one per `SourceErrorKind`. */
export type UpstreamReason = `upstream-${SourceErrorKind}`;

/** Closed set of mutation refusal/failure reasons. Every value is safe to put in a metric label. */
export type MutationReason =
  | "untrusted-identity"      // no trusted identity
  | "cross-origin"            // same-origin check failed
  | "capability-false"        // capability false for a non-health reason
  | "write-path-degraded"     // capability false because its store is unhealthy
  | "invalid-body"            // content-type, JSON parse, strict schema, domain bounds
  | "body-too-large"          // > CONTRACT_LIMITS.mutation.bodyBytes
  | "missing-idempotency-key" // absent or malformed Idempotency-Key
  | "idempotency-conflict"    // same key, different body hash
  | "audit-unavailable"       // attempted-record I/O failure
  | "alert-not-firing"        // ack target not in the latest cycle
  | "silence-gone"            // expire of a missing/already-expired silence
  | "entity-not-found"        // proposal target not in the estate
  | "stale-proposal"          // `seen` differs from the current declared value
  | "write-failed"            // ack/proposal store persist failed
  | "internal"                // encoder defect (refusal) or handler throw (failed)
  | "device-unauthorized"     // X-Pulse-Device is malformed, repeated, unknown or revoked, or push is not active
  | "client-not-permitted"    // a paired device called an operation other than the four phone actions
  | UpstreamReason;

/** Every MutationReason, in declaration order, for exhaustive tables and tests. */
export const MUTATION_REASONS: readonly MutationReason[] = Object.freeze([
  "untrusted-identity", "cross-origin", "capability-false", "write-path-degraded", "invalid-body",
  "body-too-large", "missing-idempotency-key", "idempotency-conflict", "audit-unavailable",
  "alert-not-firing", "silence-gone", "entity-not-found", "stale-proposal", "write-failed", "internal",
  "device-unauthorized", "client-not-permitted",
  "upstream-timeout", "upstream-transport", "upstream-upstream-status", "upstream-malformed-json",
  "upstream-invalid-shape", "upstream-incompatible", "upstream-overflow", "upstream-disabled",
] as const);

/** Successful (or replayed) mutation response body. Status 200 or 201. */
export interface MutationSuccess<R> {
  /** Always "succeeded" on 2xx. */
  readonly outcome: "succeeded";
  /** Server request id; also sent as the X-Request-Id header. */
  readonly requestId: string;
  /** Mutation-specific result (see the per-endpoint result types). */
  readonly result: R;
}

/**
 * Refusal/failure body: exactly the standard `ErrorEnvelope`. Mutation data rides in the scalar `details` map;
 * the API convention is unchanged.
 */
export interface MutationRefusal {
  /** An existing ApiErrorCode: INVALID_REQUEST | UNAUTHORIZED | TARGET_NOT_FOUND | SOURCE_UNAVAILABLE | SOURCE_TIMEOUT | INTERNAL_ERROR. */
  readonly code: ApiErrorCode;
  /** Fixed ERROR_MESSAGES text for `code`; clients ignore it for mutations and render `details.reason`. */
  readonly message: string;
  /** Scalar details. */
  readonly details: {
    /** Bounded machine reason. */
    readonly reason: MutationReason;
    /** Request id when one was assigned. */
    readonly requestId?: string;
    /** Invalid body paths (dot-joined; no values), comma-joined, ≤ 512 bytes. */
    readonly fields?: string;
  };
}

/** Response body of a successful acknowledge. */
export type SetAckResponse = MutationSuccess<SetAckResult>;
/** Response body of a successful remove-acknowledgement. */
export type RemoveAckResponse = MutationSuccess<RemoveAckResult>;
/** Response body of a successful silence creation. */
export type CreateSilenceResponse = MutationSuccess<CreateSilenceResult>;
/** Response body of a successful silence expiry. */
export type ExpireSilenceResponse = MutationSuccess<ExpireSilenceResult>;
