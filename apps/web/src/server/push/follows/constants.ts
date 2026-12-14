// Constants for Live Activity follows: the persisted follow store, the liveactivity APNs requests and the follow
// routes. Limit-based values derive from CONTRACT_LIMITS.liveActivity so the server and the app share one bound.

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";

/** File name under `<dataDir>/push/`. */
export const FOLLOWS_FILE_NAME = "follows.json" as const;
/** Refuse to parse a follows.json larger than this (300 follows ≈ 300 KB). Larger → quarantined. */
export const FOLLOWS_FILE_MAX_BYTES = 1_048_576;
/** Followed alerts per device. */
export const FOLLOW_MAX_PER_DEVICE = CONTRACT_LIMITS.liveActivity.maxFollowsPerDevice; // 3
/** Follow lifetime from its startedAt, milliseconds. */
export const FOLLOW_LIFETIME_MS = CONTRACT_LIMITS.liveActivity.maxLifetimeSeconds * 1000; // 28_800_000
/** aps["stale-date"] = timestamp + this (equals the app's Live Activity stale interval). */
export const FOLLOW_STALE_SECONDS = 900;
/** aps["dismissal-date"] = timestamp + this on `end` (equals the app's Live Activity dismiss interval). */
export const FOLLOW_DISMISS_SECONDS = 900;
/** apns-priority for `end` and for any status change. */
export const FOLLOW_PRIORITY_STATUS = "10" as const;
/** apns-priority for every other update. */
export const FOLLOW_PRIORITY_OTHER = "5" as const;
/** Payload bound (Apple's Live Activity limit). */
export const FOLLOW_PAYLOAD_MAX_BYTES = CONTRACT_LIMITS.liveActivity.payloadBytes; // 4096
/** Appended to the configured APNs topic for liveactivity requests. */
export const LIVE_ACTIVITY_TOPIC_SUFFIX = ".push-type.liveactivity" as const;
/** Failed `end` attempts before the follow is dropped anyway. */
export const FOLLOW_END_MAX_ATTEMPTS = 3;
/** Accepted clock skew for a startedAt in the future. */
export const FOLLOW_START_SKEW_MS = 5 * 60_000;
/** Byte cap applied to free text by the payload bounding step before giving up. */
export const FOLLOW_TEXT_FALLBACK_BYTES = 128;
