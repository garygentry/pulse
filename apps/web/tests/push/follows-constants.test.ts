// apps/web/tests/push/follows-constants.test.ts — the Live Activity follow constants and their derivation from
// CONTRACT_LIMITS.liveActivity.

import { describe, expect, test } from "bun:test";

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import * as constants from "../../src/server/push/follows/constants.js";

describe("push/follows/constants", () => {
  test("exports exactly the follow constants with their stated values", () => {
    expect({ ...constants }).toEqual({
      FOLLOWS_FILE_NAME: "follows.json",
      FOLLOWS_FILE_MAX_BYTES: 1_048_576,
      FOLLOW_MAX_PER_DEVICE: 3,
      FOLLOW_LIFETIME_MS: 28_800_000,
      FOLLOW_STALE_SECONDS: 900,
      FOLLOW_DISMISS_SECONDS: 900,
      FOLLOW_PRIORITY_STATUS: "10",
      FOLLOW_PRIORITY_OTHER: "5",
      FOLLOW_PAYLOAD_MAX_BYTES: 4096,
      LIVE_ACTIVITY_TOPIC_SUFFIX: ".push-type.liveactivity",
      FOLLOW_END_MAX_ATTEMPTS: 3,
      FOLLOW_START_SKEW_MS: 300_000,
      FOLLOW_TEXT_FALLBACK_BYTES: 128,
    });
  });

  test("limit-based constants derive from CONTRACT_LIMITS.liveActivity", () => {
    expect(constants.FOLLOW_MAX_PER_DEVICE).toBe(CONTRACT_LIMITS.liveActivity.maxFollowsPerDevice);
    expect(constants.FOLLOW_LIFETIME_MS).toBe(CONTRACT_LIMITS.liveActivity.maxLifetimeSeconds * 1000);
    expect(constants.FOLLOW_PAYLOAD_MAX_BYTES).toBe(CONTRACT_LIMITS.liveActivity.payloadBytes);
  });
});
