// Follow route handlers: PUT and DELETE /api/push/device/follows/:fingerprint. The dispatcher has already
// authorised the device credential, validated the fingerprint segment and parsed the body; these handlers apply the
// follow rules (token, start window, environment, alert presence, per-device limit) and persist the follow.

import { APNS_TOKEN_PATTERN } from "@pulse/web-data/contract";
import type { CycleState } from "@pulse/web-data/cycle";
import type { FollowBody, FollowResult } from "@pulse/web-data/wire";

import { log } from "../../log.js";
import { pushJson, pushNoContent } from "../handlers/redeem.js";
import type { Clock } from "../ids.js";
import { pushErrorResponse } from "../refusal.js";
import type { RegistryStore } from "../registry/store.js";
import { FOLLOW_LIFETIME_MS, FOLLOW_MAX_PER_DEVICE, FOLLOW_START_SKEW_MS } from "./constants.js";
import type { FollowKey, FollowRecord, FollowStore } from "./store.js";

/** What the follow handlers need; built once by bootstrap. */
export interface FollowHandlerDeps {
  /** The persisted follow registry. */
  readonly follows: FollowStore;
  /** The device registry, re-read to catch a device removed since authorisation. */
  readonly registry: RegistryStore;
  /** Time source for the start window. */
  readonly clock: Clock;
  /** The latest published cycle, or null before the first one. */
  readonly latestCycle: () => CycleState | null;
  /** Ask the scheduler to diff this follow now (the first push after a follow). */
  readonly schedule: (key: FollowKey) => void;
}

/**
 * PUT /api/push/device/follows/:fingerprint. Creates or replaces the device's follow of one alert.
 * 200 FollowResult | 400 INVALID_REQUEST {fields} | 401 UNAUTHORIZED | 404 alert-not-found | 409 follow-limit
 * | 503 PUSH_UNAVAILABLE.
 */
export async function handleFollow(
  deps: FollowHandlerDeps,
  deviceId: string,
  fingerprint: string,
  body: FollowBody,
): Promise<Response> {
  // 1. Token, normalised to lowercase.
  const activityToken = body.activityToken.toLowerCase();
  if (!APNS_TOKEN_PATTERN.test(activityToken)) return pushErrorResponse("invalid-body", { fields: "activityToken" });

  // 2. Start window: not too far in the future, not already over.
  const startedMs = Date.parse(body.startedAt);
  const now = deps.clock.nowMs();
  if (!Number.isFinite(startedMs) || startedMs > now + FOLLOW_START_SKEW_MS || startedMs + FOLLOW_LIFETIME_MS <= now) {
    return pushErrorResponse("invalid-body", { fields: "startedAt" });
  }

  // 3. The device, re-read: removed since authorisation → 401; never registered an environment → 400.
  const device = deps.registry.get(deviceId);
  if (device === undefined) return pushErrorResponse("unauthorized");
  if (device.environment === null) return pushErrorResponse("invalid-body", { fields: "environment" });

  // 4–5. The alert must be in the latest published list.
  const cycle = deps.latestCycle();
  if (cycle === null) return pushErrorResponse("unavailable");
  if (!cycle.alerts.value.alerts.some((a) => a.fingerprint === fingerprint)) return pushErrorResponse("alert-not-found");

  // 6–7. Persist.
  const record: FollowRecord = {
    deviceId,
    fingerprint,
    activityToken,
    environment: device.environment,
    startedAt: new Date(startedMs).toISOString(),
    endsAt: new Date(startedMs + FOLLOW_LIFETIME_MS).toISOString(),
    lastSentHash: null,
    lastSentAt: null,
    lastState: null,
  };
  const result = await deps.follows.upsert(record, FOLLOW_MAX_PER_DEVICE);
  if (!result.ok) return pushErrorResponse(result.kind === "limit" ? "follow-limit" : "unavailable");

  // 8. Race guard: the device's removal cascade may have run before the upsert committed.
  const key: FollowKey = { deviceId, fingerprint };
  if (deps.registry.get(deviceId) === undefined) {
    await deps.follows.remove(key);
    return pushErrorResponse("unauthorized");
  }

  // 9–10. First diff, answer, log (never the token).
  deps.schedule(key);
  log({ event: "push_follow_set", ok: true, deviceId, fingerprint, kind: result.kind });
  return pushJson(200, { fingerprint, endsAt: record.endsAt } satisfies FollowResult);
}

/**
 * DELETE /api/push/device/follows/:fingerprint. Idempotent: 204 with an empty body whether or not a follow existed
 * | 503 PUSH_UNAVAILABLE when the write failed. Sends no push; the app ends its own activity first.
 */
export async function handleUnfollow(deps: FollowHandlerDeps, deviceId: string, fingerprint: string): Promise<Response> {
  const outcome = await deps.follows.remove({ deviceId, fingerprint });
  if (outcome === "write-failed") return pushErrorResponse("unavailable");
  if (outcome === "removed") log({ event: "push_follow_removed", ok: true, deviceId, fingerprint, reason: "unfollow" });
  return pushNoContent();
}
