// apps/web/src/server/push/follows/sender.ts — the Live Activity sender: builds one APNs `liveactivity` request
// from an AlertActivityState (bounded to the payload cap), sends it to a follow's activity token, classifies the
// answer, and reports a result for the follow engine. It never touches the device registry and never writes
// `lastDelivery`; follow bookkeeping is the caller's job. No log line carries the activity token or the body.

import { truncateUtf8 } from "@pulse/web-data/contract";
import type { AlertActivityEvent, AlertActivityState, LiveActivityPayload } from "@pulse/web-data/wire";

import { createKeyedLogLimiter, log as defaultLog, type KeyedLogLimiter, type LogEvent } from "../../log.js";
import { recordPushLiveActivity, type LiveActivityOutcome } from "../../routes/metrics.js";
import type { ApnsClassification, ApnsClient, ApnsRequest, ApnsResult } from "../apns/client.js";
import { PUSH_LIMITS } from "../constants.js";
import { classifyApnsResponse } from "../dispatch/classify.js";
import type { DeliveryMonitor } from "../dispatch/queue.js";
import {
  FOLLOW_DISMISS_SECONDS,
  FOLLOW_PAYLOAD_MAX_BYTES,
  FOLLOW_STALE_SECONDS,
  FOLLOW_TEXT_FALLBACK_BYTES,
  LIVE_ACTIVITY_TOPIC_SUFFIX,
} from "./constants.js";
import type { FollowRecord } from "./store.js";

/** UTF-8 byte cap for `severity` when a state is bounded to fit the payload cap. */
export const FOLLOW_SEVERITY_MAX_BYTES = 32;

const UTF8 = new TextEncoder();

/** Why an activity ends: the alert resolved, or the follow reached its lifetime limit. */
export type LiveActivityEndReason = "resolved" | "lifetime";

/** Input of {@link buildLiveActivityRequest}. */
export interface LiveActivityRequestInput {
  /** The app's bundle topic; the Live Activity suffix is appended here. */
  readonly topic: string;
  /** Live Activity event. */
  readonly event: AlertActivityEvent;
  /** Content state to send. */
  readonly state: AlertActivityState;
  /** Requested priority; an `end` is always sent at "10". */
  readonly priority: "10" | "5";
  /** Current epoch ms. */
  readonly nowMs: number;
  /** The follow's end, epoch ms; drives `apns-expiration`. */
  readonly endsAtMs: number;
  /** `end` only. A `lifetime` end is stale at once: the alert may go on, but nothing will update the activity. */
  readonly endReason?: LiveActivityEndReason;
}

/** Result of {@link buildLiveActivityRequest}. */
export type LiveActivityRequestResult =
  | {
      readonly ok: true;
      /** The APNs request, body within FOLLOW_PAYLOAD_MAX_BYTES. */
      readonly request: ApnsRequest;
      /** The state actually encoded (bounded when the original did not fit). */
      readonly sentState: AlertActivityState;
    }
  | {
      readonly ok: false;
      /** The bounded state still did not fit. */
      readonly reason: "payload-too-large";
    };

/** Result of {@link sendLiveActivity}. */
export interface LiveActivitySendResult {
  /** Metric outcome of this attempt. */
  readonly outcome: LiveActivityOutcome;
  /** Sanitised failure reason; null when sent. */
  readonly reason: string | null;
  /** True when retrying the same request cannot succeed (a non-auth, non-transient APNs refusal). */
  readonly permanent: boolean;
  /** The state Apple accepted; null unless sent. */
  readonly sentState: AlertActivityState | null;
}

/** Dependencies of {@link sendLiveActivity}. */
export interface LiveActivitySenderDeps {
  /** The shared APNs client. */
  readonly apns: ApnsClient;
  /** The shared delivery monitor (last success, auth latch). */
  readonly monitor: DeliveryMonitor;
  /** The app's bundle topic. */
  readonly topic: string;
  /** Log sink; defaults to the server's structured `log`. */
  readonly log?: (evt: LogEvent) => void;
  /** Failure-line limiter; defaults to a module-wide one on the system clock. */
  readonly logLimiter?: KeyedLogLimiter;
}

/**
 * Bound the free-text fields of a state so a payload fits: `name`, `ackBy` and `target.id` to
 * FOLLOW_TEXT_FALLBACK_BYTES and `severity` to FOLLOW_SEVERITY_MAX_BYTES, each on whole code points.
 *
 * @param state - The state to bound.
 * @returns A new state; the input is not modified.
 */
export function boundActivityState(state: AlertActivityState): AlertActivityState {
  return {
    ...state,
    name: truncateUtf8(state.name, FOLLOW_TEXT_FALLBACK_BYTES),
    severity: truncateUtf8(state.severity, FOLLOW_SEVERITY_MAX_BYTES),
    target: state.target === null ? null : { ...state.target, id: truncateUtf8(state.target.id, FOLLOW_TEXT_FALLBACK_BYTES) },
    ackBy: state.ackBy === null ? null : truncateUtf8(state.ackBy, FOLLOW_TEXT_FALLBACK_BYTES),
  };
}

function encodePayload(event: AlertActivityEvent, state: AlertActivityState, timestamp: number, staleDate: number): Uint8Array {
  const payload: LiveActivityPayload = {
    aps: {
      timestamp,
      event,
      "content-state": state,
      "stale-date": staleDate,
      ...(event === "end" ? { "dismissal-date": timestamp + FOLLOW_DISMISS_SECONDS } : {}),
    },
  };
  return UTF8.encode(JSON.stringify(payload));
}

/**
 * Build the APNs request for one Live Activity push. Pure; never throws for a well-formed state.
 *
 * @param input - Topic, event, state, priority, current time and the follow's end.
 * @returns The request and the state it encodes, or `payload-too-large` when even the bounded state does not fit.
 */
export function buildLiveActivityRequest(input: LiveActivityRequestInput): LiveActivityRequestResult {
  const timestamp = Math.floor(input.nowMs / 1000);
  const staleAtOnce = input.event === "end" && input.endReason === "lifetime";
  const staleDate = staleAtOnce ? timestamp : timestamp + FOLLOW_STALE_SECONDS;
  let sentState = input.state;
  let body = encodePayload(input.event, sentState, timestamp, staleDate);
  if (body.length > FOLLOW_PAYLOAD_MAX_BYTES) {
    sentState = boundActivityState(input.state);
    body = encodePayload(input.event, sentState, timestamp, staleDate);
    if (body.length > FOLLOW_PAYLOAD_MAX_BYTES) return { ok: false, reason: "payload-too-large" };
  }
  return {
    ok: true,
    sentState,
    request: {
      headers: {
        "apns-push-type": "liveactivity",
        "apns-topic": `${input.topic}${LIVE_ACTIVITY_TOPIC_SUFFIX}`,
        "apns-priority": input.event === "end" ? "10" : input.priority,
        "apns-expiration": String(Math.max(Math.floor(input.endsAtMs / 1000), timestamp)),
      },
      body,
    },
  };
}

let defaultLimiter: KeyedLogLimiter | null = null;
function sharedLimiter(): KeyedLogLimiter {
  defaultLimiter ??= createKeyedLogLimiter(PUSH_LIMITS.deliveryFailedLogIntervalMs);
  return defaultLimiter;
}

/**
 * Send one Live Activity push to a follow's activity token. Never rejects. Records
 * `pulse_web_push_live_activity_total{event,outcome}` exactly once per call and logs a rate-limited
 * `push_live_activity_failed` line on failure. It updates the delivery monitor but never the device registry.
 *
 * @param deps - APNs client, delivery monitor, topic, and optional log seams.
 * @param follow - The follow to push to.
 * @param event - Live Activity event.
 * @param state - Content state.
 * @param priority - Requested priority ("10" for a status change, "5" otherwise).
 * @param nowMs - Current epoch ms.
 * @param endReason - Why the activity ends; only for an `end`.
 * @returns What happened, for the follow engine.
 */
export async function sendLiveActivity(
  deps: LiveActivitySenderDeps,
  follow: FollowRecord,
  event: AlertActivityEvent,
  state: AlertActivityState,
  priority: "10" | "5",
  nowMs: number,
  endReason?: LiveActivityEndReason,
): Promise<LiveActivitySendResult> {
  const emit = deps.log ?? defaultLog;
  const limiter = deps.logLimiter ?? sharedLimiter();

  const fail = (
    classification: string,
    status: number | null,
    reason: string,
    permanent: boolean,
  ): LiveActivitySendResult => {
    recordPushLiveActivity(event, "failed");
    if (limiter.allow(`${follow.deviceId}|${follow.fingerprint}`)) {
      // `event` names the log line, so the Live Activity event goes in `activityEvent`.
      emit({
        event: "push_live_activity_failed",
        ok: false,
        deviceId: follow.deviceId,
        fingerprint: follow.fingerprint,
        activityEvent: event,
        classification,
        status,
        reason,
      });
    }
    return { outcome: "failed", reason, permanent, sentState: null };
  };

  const built = buildLiveActivityRequest({
    topic: deps.topic,
    event,
    state,
    priority,
    nowMs,
    endsAtMs: Date.parse(follow.endsAt),
    ...(endReason !== undefined ? { endReason } : {}),
  });
  if (!built.ok) return fail("payload-too-large", null, built.reason, true);

  let result: ApnsResult;
  try {
    result = await deps.apns.send(follow.environment, follow.activityToken, built.request);
  } catch {
    result = { kind: "error", error: "connection" };
  }
  const status = result.kind === "response" ? result.status : null;
  const c: ApnsClassification = classifyApnsResponse(result);

  switch (c.kind) {
    case "delivered":
      deps.monitor.noteSuccess(nowMs);
      recordPushLiveActivity(event, "sent");
      return { outcome: "sent", reason: null, permanent: false, sentState: built.sentState };
    case "dead-token":
      deps.monitor.noteTokenAccepted();
      recordPushLiveActivity(event, "dead_token");
      return { outcome: "dead_token", reason: c.reason, permanent: false, sentState: null };
    case "auth-failed":
      deps.monitor.noteAuthFailed(status ?? 403, c.reason);
      return fail("auth-failed", status, c.reason, false);
    case "auth-expired":
      return fail("auth-expired", status, "ExpiredProviderToken", false);
    case "transient":
      return fail("transient", status, c.reason, false);
    case "permanent":
      if (status !== 403) deps.monitor.noteTokenAccepted();
      return fail("permanent", status, c.reason, true);
  }
}
