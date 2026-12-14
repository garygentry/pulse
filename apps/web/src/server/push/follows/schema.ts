// Strict schemas for the persisted follow registry (`<dataDir>/push/follows.json`) and the follow PUT body. Unknown
// members are refused at every level, as for devices.json.

import { z, type ZodType, type ZodTypeDef } from "zod";
import { APNS_TOKEN_PATTERN, DEVICE_ID_PATTERN } from "@pulse/web-data/contract";
import type { AlertActivityState, FollowBody } from "@pulse/web-data/wire";

import { AM_FINGERPRINT_PATTERN } from "../constants.js";
import type { FollowsFile } from "./store.js";

const INSTANT_MAX_CHARS = 64;
const SHA256_HEX_PATTERN = /^[0-9a-f]{64}$/;
/** Generous bounds for a persisted state; the sender bounds the payload separately. */
const STATE_TEXT_MAX_CHARS = 1024;

const instant = z
  .string()
  .max(INSTANT_MAX_CHARS)
  .refine((s) => Number.isFinite(Date.parse(s)), "instant");
const targetSchema = z
  .object({ kind: z.enum(["host", "service", "endpoint"]), id: z.string().min(1).max(STATE_TEXT_MAX_CHARS) })
  .strict();

/** Strict schema of a persisted AlertActivityState. */
export const activityStateSchema: ZodType<AlertActivityState, ZodTypeDef, unknown> = z
  .object({
    status: z.enum(["firing", "acknowledged", "silenced", "resolved"]),
    name: z.string().max(STATE_TEXT_MAX_CHARS),
    severity: z.string().max(STATE_TEXT_MAX_CHARS),
    target: targetSchema.nullable(),
    startsAt: instant,
    ackBy: z.string().max(STATE_TEXT_MAX_CHARS).nullable(),
    ackAt: instant.nullable(),
    silencedUntil: instant.nullable(),
    resolvedAt: instant.nullable(),
  })
  .strict();

const followRecordSchema = z
  .object({
    deviceId: z.string().regex(DEVICE_ID_PATTERN),
    fingerprint: z.string().regex(AM_FINGERPRINT_PATTERN),
    activityToken: z.string().regex(APNS_TOKEN_PATTERN),
    environment: z.enum(["sandbox", "production"]),
    startedAt: instant,
    endsAt: instant,
    lastSentHash: z.string().regex(SHA256_HEX_PATTERN).nullable(),
    lastSentAt: instant.nullable(),
    lastState: activityStateSchema.nullable(),
  })
  .strict();

/** Strict schema of follows.json. Duplicate (deviceId, fingerprint) pairs and per-device overflow are checked after parse. */
export const followsFileSchema: ZodType<FollowsFile, ZodTypeDef, unknown> = z
  .object({ formatVersion: z.literal(1), follows: z.array(followRecordSchema) })
  .strict();

/** The follow PUT body. Token case is normalised by the handler. */
export const followBodySchema: ZodType<FollowBody, ZodTypeDef, unknown> = z
  .object({
    activityToken: z.string().max(200).regex(/^[0-9A-Fa-f]{64,200}$/),
    startedAt: instant.refine((s) => s.endsWith("Z"), "startedAt must be UTC"),
  })
  .strict();
