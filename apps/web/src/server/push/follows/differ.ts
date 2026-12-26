// Follow differ: decides, for one follow and one published cycle, what (if anything) to push to the device's Live
// Activity. Pure: no I/O, no clock reads, no logging. The scheduler passes the clock reading in.

import { createHash } from "node:crypto";
import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import { canonicalJson } from "@pulse/web-data/cycle";
import type { CycleState } from "@pulse/web-data/cycle";
import type { ActiveAlert, AlertActivityState, AlertsPayload } from "@pulse/web-data/wire";

import type { AckRecord } from "../../mutations/stores/ack-store.js";
import { FOLLOW_STALE_SECONDS } from "./constants.js";
import type { FollowRecord } from "./store.js";

/** Overlay applied by a write nudge on top of the latest cycle. */
export interface NudgeOverlay {
  /**
   * The ack store's current record for the fingerprint: an AckRecord, `null` (no ack, e.g. just removed), or
   * `undefined` (no ack source attached; keep the cycle's ack).
   */
  readonly ack: AckRecord | null | undefined;
  /** A silence just created for this alert, or null. */
  readonly silence: { readonly id: string; readonly endsAt: string } | null;
}

/** What the cycle says about one fingerprint. */
export type AlertPresence =
  | { readonly kind: "present"; readonly alert: ActiveAlert }
  /** Absent from a current, untrimmed alert list. */
  | { readonly kind: "resolved" }
  /** Absent, but the list is not current or is at its cap, so absence proves nothing. */
  | { readonly kind: "unknown" };

/** The scheduler's decision for one follow. */
export type FollowDecision =
  /** Unchanged; nothing to send. */
  | { readonly kind: "none" }
  /** Alertmanager is not current, so nothing new can be vouched for; send nothing and let the activity go stale. */
  | { readonly kind: "skip"; readonly why: "alerts-not-current" }
  | {
      readonly kind: "update";
      readonly state: AlertActivityState;
      readonly hash: string;
      readonly priority: "10" | "5";
    }
  | {
      readonly kind: "end";
      readonly state: AlertActivityState;
      readonly hash: string;
      readonly why: "resolved" | "lifetime";
    }
  /** Delete the follow without a push (nothing was ever shown). */
  | { readonly kind: "drop"; readonly why: "lifetime-no-state" };

/** Milliseconds after the last accepted push at which an unchanged alert is re-sent, ahead of its stale-date. */
const REFRESH_AFTER_MS = (FOLLOW_STALE_SECONDS - 120) * 1000;

/**
 * Locate the follow's alert in a cycle. An absent alert counts as resolved only when Alertmanager is current and
 * the list is below its cap; a stale last-good list or a trimmed list cannot prove the alert is gone.
 * @param alerts      - The cycle's alerts payload.
 * @param fingerprint - The followed fingerprint.
 * @param alertCap    - The alert list cap.
 */
export function alertPresence(alerts: AlertsPayload, fingerprint: string, alertCap: number): AlertPresence {
  const alert = alerts.alerts.find((a) => a.fingerprint === fingerprint);
  if (alert !== undefined) return { kind: "present", alert };
  if (alerts.alertmanager.state === "current" && alerts.alerts.length < alertCap) return { kind: "resolved" };
  return { kind: "unknown" };
}

/**
 * Derive the content-state for a present alert. Precedence: silenced > acknowledged > firing; `inhibited` shows as
 * firing. Ack fields are filled whenever an ack exists, even while silenced.
 * @param alert    - The alert from the cycle.
 * @param silences - The cycle's silences.
 * @param overlay  - Nudge overlay, or null on a cycle diff.
 */
export function activityStateFor(
  alert: ActiveAlert,
  silences: AlertsPayload["silences"],
  overlay: NudgeOverlay | null,
): AlertActivityState {
  let ackBy: string | null;
  let ackAt: string | null;
  const overlayAck = overlay === null ? undefined : overlay.ack;
  if (overlayAck === null) {
    ackBy = null;
    ackAt = null;
  } else if (overlayAck !== undefined) {
    ackBy = overlayAck.actor.displayName;
    ackAt = overlayAck.at;
  } else {
    ackBy = alert.ack?.by ?? null;
    ackAt = alert.ack?.at ?? null;
  }

  const ends: string[] = [];
  for (const s of silences) {
    if (s.state === "active" && alert.silencedBy.includes(s.id)) ends.push(s.endsAt);
  }
  const overlaySilence = overlay === null ? null : overlay.silence;
  if (overlaySilence !== null) ends.push(overlaySilence.endsAt);
  let silencedUntil: string | null = null;
  let latestMs = Number.NEGATIVE_INFINITY;
  for (const end of ends) {
    const ms = Date.parse(end);
    if (silencedUntil === null || ms > latestMs) {
      silencedUntil = end;
      latestMs = ms;
    }
  }

  const status =
    alert.state === "silenced" || overlaySilence !== null ? "silenced" : ackBy !== null ? "acknowledged" : "firing";

  return {
    status,
    name: alert.name,
    severity: alert.severity,
    target: alert.target,
    startsAt: alert.startsAt,
    ackBy,
    ackAt,
    silencedUntil,
    resolvedAt: null,
  };
}

/**
 * The resolved content-state built from the last one sent, or null when nothing was ever sent.
 * @param last          - The last accepted state.
 * @param resolvedAtIso - When the server learned of the resolution (the cycle's observation time).
 */
export function resolvedStateFrom(last: AlertActivityState | null, resolvedAtIso: string): AlertActivityState | null {
  if (last === null) return null;
  return { ...last, status: "resolved", resolvedAt: resolvedAtIso };
}

/** sha256 hex of `canonicalJson(state)`: field-order independent; identical states hash identically. */
export function activityStateHash(state: AlertActivityState): string {
  return createHash("sha256").update(canonicalJson(state)).digest("hex");
}

function endWith(state: AlertActivityState, why: "resolved" | "lifetime"): FollowDecision {
  return { kind: "end", state, hash: activityStateHash(state), why };
}

/**
 * Decide what to send for one follow. A changed state is always sent, because acknowledgements are Pulse's own and
 * stay true while Alertmanager is down. An unchanged state is refreshed only while the alert list is current: a
 * refresh moves the stale-date, so refreshing a last-good list would present old data as live.
 * @param follow  - The stored record.
 * @param cycle   - The cycle to diff against.
 * @param overlay - Nudge overlay, or null.
 * @param nowMs   - The scheduler's clock reading.
 */
export function decideFollow(
  follow: FollowRecord,
  cycle: CycleState,
  overlay: NudgeOverlay | null,
  nowMs: number,
): FollowDecision {
  const alerts = cycle.alerts.value;
  const observedAt = cycle.observation.observedAt;
  const presence = alertPresence(alerts, follow.fingerprint, CONTRACT_LIMITS.alerts.alerts);

  if (nowMs >= Date.parse(follow.endsAt)) {
    if (presence.kind === "present") {
      return endWith(activityStateFor(presence.alert, alerts.silences, overlay), "lifetime");
    }
    const last = presence.kind === "resolved" ? resolvedStateFrom(follow.lastState, observedAt) : follow.lastState;
    return last === null ? { kind: "drop", why: "lifetime-no-state" } : endWith(last, "lifetime");
  }

  if (presence.kind === "resolved") {
    const state = resolvedStateFrom(follow.lastState, observedAt);
    return state === null ? { kind: "drop", why: "lifetime-no-state" } : endWith(state, "resolved");
  }
  if (presence.kind === "unknown") return { kind: "skip", why: "alerts-not-current" };

  const state = activityStateFor(presence.alert, alerts.silences, overlay);
  const hash = activityStateHash(state);
  if (hash === follow.lastSentHash) {
    if (follow.lastSentAt !== null && nowMs - Date.parse(follow.lastSentAt) >= REFRESH_AFTER_MS) {
      if (alerts.alertmanager.state !== "current") return { kind: "skip", why: "alerts-not-current" };
      return { kind: "update", state, hash, priority: "5" };
    }
    return { kind: "none" };
  }
  const statusChanged = follow.lastState === null || follow.lastState.status !== state.status;
  return { kind: "update", state, hash, priority: statusChanged ? "10" : "5" };
}
