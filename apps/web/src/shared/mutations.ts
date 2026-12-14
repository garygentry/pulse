// apps/web/src/shared/mutations.ts — shared mutation wire types and constants.
//
// Imported directly by server AND client. The mutation wire types are re-exported from `@pulse/web-data/wire`;
// the runtime constants stay local, so the browser bundle does not import the `/wire` barrel's values. Bundled
// into the browser: no `node:*` imports and no import from `server/`. Package imports are type-only: a value
// import of `@pulse/core/proposals` would bundle its zod schemas into the browser (build-budget.test.ts), so the
// rationale bounds are literals typed as the core constants' literal types (drift fails typecheck) and pinned at
// runtime (against core and CONTRACT_LIMITS.mutation) by mutations-shared.test.ts.

import type { MutationReason } from "@pulse/web-data/wire";
import type {
  PROPOSAL_RATIONALE_MAX_CHARS,
  PROPOSAL_RATIONALE_MIN_CHARS,
  ProposableField,
  ProposalChange,
  ProposalState,
  ProposalValue,
} from "@pulse/core/proposals";

export type {
  SetAckBody, SetAckResult, RemoveAckBody, RemoveAckResult, CreateSilenceBody, CreateSilenceResult,
  ExpireSilenceBody, ExpireSilenceResult, SilenceMatcherInput, MutationReason, UpstreamReason, MutationSuccess,
  MutationRefusal,
} from "@pulse/web-data/wire";

// ── MutationReason runtime list (closed, bounded — REQ-SEAM-03, REQ-OBS-01) ───────────────────────

/** Every MutationReason, in the wire list's order, for exhaustive tables and tests. */
export const MUTATION_REASONS: readonly MutationReason[] = [
  "untrusted-identity", "cross-origin", "capability-false", "write-path-degraded", "invalid-body",
  "body-too-large", "missing-idempotency-key", "idempotency-conflict", "audit-unavailable",
  "alert-not-firing", "silence-gone", "entity-not-found", "stale-proposal", "write-failed", "internal",
  "device-unauthorized", "client-not-permitted",
  "upstream-timeout", "upstream-transport", "upstream-upstream-status", "upstream-malformed-json",
  "upstream-invalid-shape", "upstream-incompatible", "upstream-overflow", "upstream-disabled",
] as const;

// ── Proposal body and result types ───────────────────────────────────────────────────────────────

/** POST /api/mutations/proposals body (REQ-PROP-02). `seen`/`proposed` validated per field by the core proposal schema. */
export interface CreateProposalBody {
  /** Target entity: kind plus web drilldown id (≤ PROPOSAL_TARGET_ID_MAX_BYTES). */
  readonly target: { readonly kind: "host" | "service"; readonly id: string };
  /** 1–PROPOSAL_CHANGES_MAX changes with unique fields. */
  readonly changes: readonly { readonly field: ProposableField; readonly seen: ProposalValue; readonly proposed: ProposalValue }[];
  /** 10–500 chars after trim. */
  readonly rationale: string;
}
/** 201 result. */
export interface CreateProposalResult {
  /** Id of the written proposal (p-YYYYMMDDTHHMMSSZ-<8hex>). */ readonly proposalId: string;
}

// ── GET /api/proposals wire types (client-importable; ProposalStore stays server-side) ────

/** Proposal list item served by GET /api/proposals (inert text only). */
export interface ProposalView {
  /** Proposal id. */ readonly id: string;
  /** ISO-8601 UTC. */ readonly createdAt: string;
  /** Proposer displayName only. */ readonly proposer: string;
  /** The proposed field changes. */ readonly changes: readonly ProposalChange[];
  /** Proposer rationale (inert text). */ readonly rationale: string;
  /** Derived state from the result sidecar. */ readonly state: ProposalState;
  /** Reject reason when state === "rejected". */ readonly reason: string | null;
  /** Commit SHA when state === "applied". */ readonly commit: string | null;
}
/** GET /api/proposals?kind=&id= body. */
export interface ProposalListBody {
  /** Whether the proposal store is configured and readable. */ readonly enabled: boolean;
  /** Newest first, ≤ PROPOSAL_LIST_MAX. */ readonly proposals: readonly ProposalView[];
  /** Files failing parse/verify for any target. */ readonly invalidCount: number;
}

// ── Shared constants ────────────────────────────────────────────────────────────────────────

/** Default silence duration: 2 h (REQ-SIL-04). */
export const SILENCE_DEFAULT_DURATION_MS = 2 * 60 * 60 * 1000;
/** Silence duration cap: 7 d (REQ-SIL-04). */
export const SILENCE_MAX_DURATION_MS = 7 * 24 * 60 * 60 * 1000;
/** Silence duration presets: 1 h, 2 h, 4 h, 24 h, 7 d. */
export const SILENCE_PRESETS_MS = [1, 2, 4, 24, 168].map((h) => h * 3_600_000) as readonly number[];
/** Minimum matchers per silence. */
export const SILENCE_MATCHERS_MIN = 1;
/** Maximum matchers per silence. */
export const SILENCE_MATCHERS_MAX = 24;
/** Marker prefixed to every Pulse-created silence comment (REQ-SIL-05). */
export const SILENCE_COMMENT_PREFIX = "[pulse] " as const;
/** Silence comment cap in UTF-8 bytes (= SOURCE_MAX_NAME_BYTES). */
export const SILENCE_COMMENT_MAX_BYTES = 512;
/** Minimum rationale length in code points after trim (REQ-SIL-05, REQ-PROP-02); typed as the core value. */
export const RATIONALE_MIN_CHARS: typeof PROPOSAL_RATIONALE_MIN_CHARS = 10;
/** Maximum rationale length in code points after trim (REQ-SIL-05, REQ-PROP-02); typed as the core value. */
export const RATIONALE_MAX_CHARS: typeof PROPOSAL_RATIONALE_MAX_CHARS = 500;
/** Ack note cap in code points (REQ-ACK-01). */
export const ACK_NOTE_MAX_CHARS = 280;
/** A pending action not reflected after 3 core cycles is shown as "not yet reflected". */
export const PENDING_STALE_MS = 30_000;
/** The label every silence must match on. */
export const ALERTNAME_LABEL = "alertname" as const;
