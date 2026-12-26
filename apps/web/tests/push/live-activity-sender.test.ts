// apps/web/tests/push/live-activity-sender.test.ts — the Live Activity sender: the pure request builder (headers,
// priority, expiration, stale/dismissal dates, the payload bound) and sendLiveActivity against the fake APNs over
// loopback TLS (outcome per APNs answer, monitor calls, one metric per attempt, no token in any log line).

import { afterEach, beforeEach, describe, expect, spyOn, test } from "bun:test";
import { createPrivateKey } from "node:crypto";
import { readFileSync } from "node:fs";
import { join } from "node:path";

import type { AlertActivityEvent, AlertActivityState, LiveActivityPayload } from "@pulse/web-data/wire";

import { createKeyedLogLimiter, type LogEvent } from "../../src/server/log.js";
import { __resetMetricsForTest, renderMetrics, setPushMetricsProvider } from "../../src/server/routes/metrics.js";
import { getRuntimeStatus } from "../../src/server/refresh.js";
import type { ApnsSettings } from "../../src/server/push/config.js";
import { PUSH_LIMITS } from "../../src/server/push/constants.js";
import { createApnsClient, type ApnsClient } from "../../src/server/push/apns/client.js";
import { createProviderTokenSigner } from "../../src/server/push/apns/jwt.js";
import type { DeliveryMonitor } from "../../src/server/push/dispatch/queue.js";
import {
  FOLLOW_DISMISS_SECONDS,
  FOLLOW_PAYLOAD_MAX_BYTES,
  FOLLOW_STALE_SECONDS,
  FOLLOW_TEXT_FALLBACK_BYTES,
} from "../../src/server/push/follows/constants.js";
import {
  FOLLOW_SEVERITY_MAX_BYTES,
  boundActivityState,
  buildLiveActivityRequest,
  sendLiveActivity,
  type LiveActivitySenderDeps,
} from "../../src/server/push/follows/sender.js";
import type { FollowRecord } from "../../src/server/push/follows/store.js";
import { startFakeApns, type FakeApns } from "./helpers/fake-apns.js";
import { createFakeClock, createFakeTimers, type FakeTimers } from "./helpers/fakes.js";
import { createTestApnsKey } from "./helpers/keys.js";
import { createTestTls } from "./helpers/tls.js";

const tls = createTestTls();
const SKIP_REASON = "requires openssl (S-12); skipped locally when it is missing";
const TOKEN = "0".repeat(64);
const TOPIC = "com.example.pulse";
const NOW_MS = Date.UTC(2026, 10, 20, 12, 0, 0, 750);
const NOW_S = Math.floor(NOW_MS / 1000);
const ENDS_AT_MS = Date.UTC(2026, 10, 20, 20, 0, 0);
const DECODER = new TextDecoder();

const STATE: AlertActivityState = Object.freeze<AlertActivityState>({
  status: "firing",
  name: "HostDown",
  severity: "critical",
  target: { kind: "host", id: "host-a" },
  startsAt: "2026-11-20T11:00:00Z",
  ackBy: null,
  ackAt: null,
  silencedUntil: null,
  resolvedAt: null,
});

const FOLLOW: FollowRecord = Object.freeze<FollowRecord>({
  deviceId: "dev_0000000000000000",
  fingerprint: "0123456789abcdef",
  activityToken: TOKEN,
  environment: "sandbox",
  startedAt: "2026-11-20T12:00:00Z",
  endsAt: new Date(ENDS_AT_MS).toISOString(),
  lastSentHash: null,
  lastSentAt: null,
  lastState: null,
});

function decode(body: Uint8Array): LiveActivityPayload {
  return JSON.parse(DECODER.decode(body)) as LiveActivityPayload;
}

function build(over: Partial<Parameters<typeof buildLiveActivityRequest>[0]> = {}) {
  const r = buildLiveActivityRequest({
    topic: TOPIC,
    event: "update",
    state: STATE,
    priority: "5",
    nowMs: NOW_MS,
    endsAtMs: ENDS_AT_MS,
    ...over,
  });
  if (!r.ok) throw new Error(`unexpected ${r.reason}`);
  return r;
}

describe("buildLiveActivityRequest", () => {
  test("liveactivity push type, suffixed topic, no collapse id, expiration at the follow's end", () => {
    const { request, sentState } = build();
    expect(request.headers).toEqual({
      "apns-push-type": "liveactivity",
      "apns-topic": "com.example.pulse.push-type.liveactivity",
      "apns-priority": "5",
      "apns-expiration": String(Math.floor(ENDS_AT_MS / 1000)),
    });
    expect("apns-collapse-id" in request.headers).toBe(false);
    expect(sentState).toBe(STATE);
  });

  test("an end is always priority 10; an update keeps the given priority", () => {
    expect(build({ event: "end", priority: "5" }).request.headers["apns-priority"]).toBe("10");
    expect(build({ event: "end", priority: "10" }).request.headers["apns-priority"]).toBe("10");
    expect(build({ event: "update", priority: "10" }).request.headers["apns-priority"]).toBe("10");
    expect(build({ event: "update", priority: "5" }).request.headers["apns-priority"]).toBe("5");
  });

  test("apns-expiration never precedes the payload timestamp", () => {
    expect(build({ endsAtMs: NOW_MS - 60_000 }).request.headers["apns-expiration"]).toBe(String(NOW_S));
  });

  test("an update carries timestamp, content-state and stale-date, and no dismissal-date", () => {
    const body = decode(build().request.body);
    expect(body).toEqual({
      aps: { timestamp: NOW_S, event: "update", "content-state": STATE, "stale-date": NOW_S + FOLLOW_STALE_SECONDS },
    });
  });

  test("an end adds dismissal-date", () => {
    const body = decode(build({ event: "end" }).request.body);
    expect(body.aps.event).toBe("end");
    expect(body.aps["stale-date"]).toBe(NOW_S + FOLLOW_STALE_SECONDS);
    expect(body.aps["dismissal-date"]).toBe(NOW_S + FOLLOW_DISMISS_SECONDS);
  });

  test("only an end at the lifetime limit is stale at its own timestamp", () => {
    const staleDate = (over: Parameters<typeof build>[0]) => decode(build(over).request.body).aps["stale-date"];
    expect(staleDate({ event: "end", endReason: "lifetime" })).toBe(NOW_S);
    expect(staleDate({ event: "end", endReason: "resolved" })).toBe(NOW_S + FOLLOW_STALE_SECONDS);
    const ended = decode(build({ event: "end", endReason: "lifetime" }).request.body);
    expect(ended.aps["dismissal-date"]).toBe(NOW_S + FOLLOW_DISMISS_SECONDS);
  });

  test("an oversize state is bounded to fit; the bounded state is what is reported as sent", () => {
    const big: AlertActivityState = {
      ...STATE,
      name: "é".repeat(3000),
      severity: "s".repeat(200),
      ackBy: "a".repeat(2000),
      ackAt: "2026-11-20T11:30:00Z",
      target: { kind: "service", id: "x".repeat(2000) },
    };
    const { request, sentState } = build({ state: big });
    expect(request.body.length).toBeLessThanOrEqual(FOLLOW_PAYLOAD_MAX_BYTES);
    expect(sentState).toEqual(boundActivityState(big));
    expect(new TextEncoder().encode(sentState.name).length).toBeLessThanOrEqual(FOLLOW_TEXT_FALLBACK_BYTES);
    expect(sentState.name).toBe("é".repeat(FOLLOW_TEXT_FALLBACK_BYTES / 2));
    expect(sentState.severity).toBe("s".repeat(FOLLOW_SEVERITY_MAX_BYTES));
    expect(sentState.ackBy).toBe("a".repeat(FOLLOW_TEXT_FALLBACK_BYTES));
    expect(sentState.target).toEqual({ kind: "service", id: "x".repeat(FOLLOW_TEXT_FALLBACK_BYTES) });
    expect(decode(request.body).aps["content-state"]).toEqual(sentState);
  });

  test("a state within the cap is sent as is", () => {
    const name = "n".repeat(1000);
    expect(build({ state: { ...STATE, name } }).sentState.name).toBe(name);
  });

  test("boundActivityState keeps null target and ackBy, and does not modify its input", () => {
    const s = { ...STATE, target: null, ackBy: null, name: "y".repeat(300) };
    const b = boundActivityState(s);
    expect(b.target).toBeNull();
    expect(b.ackBy).toBeNull();
    expect(s.name).toHaveLength(300);
  });

  test("a state that does not fit even when bounded is payload-too-large", () => {
    const r = buildLiveActivityRequest({
      topic: TOPIC,
      event: "update",
      state: { ...STATE, startsAt: "9".repeat(FOLLOW_PAYLOAD_MAX_BYTES) },
      priority: "5",
      nowMs: NOW_MS,
      endsAtMs: ENDS_AT_MS,
    });
    expect(r).toEqual({ ok: false, reason: "payload-too-large" });
  });
});

interface MonitorCall {
  readonly fn: string;
  readonly args: readonly unknown[];
}

function recordingMonitor(calls: MonitorCall[]): DeliveryMonitor {
  return {
    noteSuccess: (...args) => calls.push({ fn: "noteSuccess", args }),
    noteTokenAccepted: (...args) => calls.push({ fn: "noteTokenAccepted", args }),
    noteAuthFailed: (...args) => calls.push({ fn: "noteAuthFailed", args }),
    logFailed: (...args) => calls.push({ fn: "logFailed", args }),
    logDropped: (...args) => calls.push({ fn: "logDropped", args }),
    forgetDevice: (...args) => calls.push({ fn: "forgetDevice", args }),
    lastSuccessAtMs: () => null,
  } as DeliveryMonitor;
}

function liveActivityCounters(): Record<string, number> {
  const out: Record<string, number> = {};
  for (const line of renderMetrics(getRuntimeStatus(), Date.now()).split("\n")) {
    const m = /^pulse_web_push_live_activity_total\{event="(\w+)",outcome="(\w+)"\} (\d+)$/.exec(line);
    if (m !== null) out[`${m[1]}|${m[2]}`] = Number(m[3]);
  }
  return out;
}

function nonZero(counters: Record<string, number>): Record<string, number> {
  return Object.fromEntries(Object.entries(counters).filter(([, v]) => v !== 0));
}

describe("sendLiveActivity: source boundaries", () => {
  test("never imports the device registry and never writes lastDelivery", () => {
    const src = readFileSync(join(import.meta.dir, "../../src/server/push/follows/sender.ts"), "utf8");
    const code = src
      .split("\n")
      .filter((line) => !/^\s*(\/\/|\*|\/\*\*)/.test(line))
      .join("\n");
    const imports = [...code.matchAll(/from "([^"]+)"/g)].map((m) => m[1]);
    expect(imports.filter((path) => path?.includes("registry"))).toEqual([]);
    expect(code).not.toMatch(/lastDelivery|removeDevice|touchSoft|DeviceStore|RegistryStore/);
  });
});

describe.skipIf(tls === null)(`sendLiveActivity against the fake APNs (${SKIP_REASON})`, () => {
  const providerKey = createTestApnsKey();
  const settings: ApnsSettings = Object.freeze({
    key: createPrivateKey(providerKey.pem),
    keyId: "ABC123DEFG",
    teamId: "TEAM456XYZ",
    topic: TOPIC,
  });

  let fake: FakeApns | undefined;
  let client: ApnsClient | undefined;
  let consoleSpy: ReturnType<typeof spyOn> | undefined;
  let consoleLines: string[] = [];

  beforeEach(() => {
    __resetMetricsForTest();
    setPushMetricsProvider(() => ({ state: "configured", devices: 1, follows: 1, lastSuccessAtMs: null }));
    consoleLines = [];
    consoleSpy = spyOn(console, "log").mockImplementation((...args: unknown[]) => {
      consoleLines.push(args.map(String).join(" "));
    });
  });

  afterEach(async () => {
    consoleSpy?.mockRestore();
    setPushMetricsProvider(null);
    __resetMetricsForTest();
    await client?.close();
    client = undefined;
    await fake?.close();
    fake = undefined;
  });

  interface Rig {
    readonly apns: FakeApns;
    readonly timers: FakeTimers;
    readonly deps: LiveActivitySenderDeps;
    readonly calls: MonitorCall[];
    readonly logs: LogEvent[];
  }

  async function rig(): Promise<Rig> {
    if (tls === null) throw new Error("unreachable");
    const apns = await startFakeApns({ tls, providerPublicKey: providerKey.publicKey });
    fake = apns;
    const clock = createFakeClock(NOW_MS);
    const timers = createFakeTimers(clock);
    const signer = createProviderTokenSigner(settings.key, settings.keyId, settings.teamId, clock);
    client = createApnsClient(settings, signer, { origins: apns.origins, ca: apns.ca, clock, timers });
    const calls: MonitorCall[] = [];
    const logs: LogEvent[] = [];
    const deps: LiveActivitySenderDeps = {
      apns: client,
      monitor: recordingMonitor(calls),
      topic: TOPIC,
      log: (e) => logs.push(e),
      // A fresh limiter per test, so every failure line is visible.
      logLimiter: createKeyedLogLimiter(PUSH_LIMITS.deliveryFailedLogIntervalMs, () => clock.nowMs()),
    };
    return { apns, timers, deps, calls, logs };
  }

  function expectNoToken(r: Rig): void {
    for (const e of r.logs) expect(JSON.stringify(e)).not.toContain(TOKEN);
    for (const line of consoleLines) expect(line).not.toContain(TOKEN);
  }

  test("200 is sent: the request reaches the token with the liveactivity headers and the monitor notes success", async () => {
    const r = await rig();
    const res = await sendLiveActivity(r.deps, FOLLOW, "update", STATE, "10", NOW_MS);
    expect(res).toEqual({ outcome: "sent", reason: null, permanent: false, sentState: STATE });
    expect(r.apns.requests).toHaveLength(1);
    const seen = r.apns.requests[0];
    if (seen === undefined) throw new Error("no request");
    expect(seen.path).toBe(`/3/device/${TOKEN}`);
    expect(seen.environment).toBe("sandbox");
    expect(seen.headers["apns-push-type"]).toBe("liveactivity");
    expect(seen.headers["apns-topic"]).toBe("com.example.pulse.push-type.liveactivity");
    expect(seen.headers["apns-priority"]).toBe("10");
    expect(seen.headers["apns-expiration"]).toBe(String(Math.floor(ENDS_AT_MS / 1000)));
    expect(seen.headers["apns-collapse-id"]).toBeUndefined();
    expect(seen.body).toEqual({
      aps: { timestamp: NOW_S, event: "update", "content-state": STATE, "stale-date": NOW_S + FOLLOW_STALE_SECONDS },
    });
    expect(r.calls).toEqual([{ fn: "noteSuccess", args: [NOW_MS] }]);
    expect(r.logs).toEqual([]);
    expect(nonZero(liveActivityCounters())).toEqual({ "update|sent": 1 });
  });

  test("410 Unregistered, 410 ExpiredToken and a reason-less 410 are dead_token", async () => {
    const r = await rig();
    r.apns.script(
      TOKEN,
      { kind: "status", status: 410, reason: "Unregistered" },
      { kind: "status", status: 410, reason: "ExpiredToken" },
      { kind: "status", status: 410 },
    );
    const reasons: Array<string | null> = [];
    for (let i = 0; i < 3; i++) {
      const res = await sendLiveActivity(r.deps, FOLLOW, "end", STATE, "5", NOW_MS);
      expect(res.outcome).toBe("dead_token");
      expect(res.permanent).toBe(false);
      expect(res.sentState).toBeNull();
      reasons.push(res.reason);
    }
    expect(reasons).toEqual(["Unregistered", "ExpiredToken", "Unregistered"]);
    expect(r.calls.map((c) => c.fn)).toEqual(["noteTokenAccepted", "noteTokenAccepted", "noteTokenAccepted"]);
    expect(nonZero(liveActivityCounters())).toEqual({ "end|dead_token": 3 });
    expectNoToken(r);
  });

  test("500 is a non-permanent failure, logged without the token", async () => {
    const r = await rig();
    r.apns.script(TOKEN, { kind: "status", status: 500, reason: "InternalServerError" });
    const res = await sendLiveActivity(r.deps, FOLLOW, "update", STATE, "5", NOW_MS);
    expect(res).toEqual({ outcome: "failed", reason: "InternalServerError", permanent: false, sentState: null });
    expect(r.calls).toEqual([]);
    expect(r.logs).toEqual([
      {
        event: "push_live_activity_failed",
        ok: false,
        deviceId: FOLLOW.deviceId,
        fingerprint: FOLLOW.fingerprint,
        activityEvent: "update",
        classification: "transient",
        status: 500,
        reason: "InternalServerError",
      },
    ]);
    expect(nonZero(liveActivityCounters())).toEqual({ "update|failed": 1 });
    expectNoToken(r);
  });

  test("a timeout is a non-permanent failure", async () => {
    const r = await rig();
    r.apns.script(TOKEN, { kind: "hang" });
    const pending = sendLiveActivity(r.deps, FOLLOW, "update", STATE, "5", NOW_MS);
    const deadline = performance.now() + 3000;
    while (r.apns.requests.length === 0) {
      if (performance.now() > deadline) throw new Error("request never arrived");
      await Bun.sleep(5);
    }
    r.timers.advance(PUSH_LIMITS.apnsRequestTimeoutMs);
    const res = await pending;
    expect(res).toEqual({ outcome: "failed", reason: "timeout", permanent: false, sentState: null });
    expect(r.logs.map((e) => [e.classification, e.status])).toEqual([["transient", null]]);
    expect(nonZero(liveActivityCounters())).toEqual({ "update|failed": 1 });
    expectNoToken(r);
  });

  test("400 is a permanent failure and the provider token counts as accepted", async () => {
    const r = await rig();
    r.apns.script(TOKEN, { kind: "status", status: 400, reason: "BadDeviceToken" });
    const res = await sendLiveActivity(r.deps, FOLLOW, "update", STATE, "5", NOW_MS);
    expect(res).toEqual({ outcome: "failed", reason: "BadDeviceToken", permanent: true, sentState: null });
    expect(r.calls).toEqual([{ fn: "noteTokenAccepted", args: [] }]);
    expect(r.logs.map((e) => e.classification)).toEqual(["permanent"]);
    expect(nonZero(liveActivityCounters())).toEqual({ "update|failed": 1 });
    expectNoToken(r);
  });

  test("403 InvalidProviderToken is an auth failure reported to the monitor", async () => {
    const r = await rig();
    r.apns.script(TOKEN, { kind: "status", status: 403, reason: "InvalidProviderToken" });
    const res = await sendLiveActivity(r.deps, FOLLOW, "update", STATE, "5", NOW_MS);
    expect(res).toEqual({ outcome: "failed", reason: "InvalidProviderToken", permanent: false, sentState: null });
    expect(r.calls).toEqual([{ fn: "noteAuthFailed", args: [403, "InvalidProviderToken"] }]);
    expect(r.logs.map((e) => e.classification)).toEqual(["auth-failed"]);
    expect(nonZero(liveActivityCounters())).toEqual({ "update|failed": 1 });
    expectNoToken(r);
  });

  test("a payload that cannot fit is counted failed, logged and never sent", async () => {
    const r = await rig();
    const state = { ...STATE, startsAt: "9".repeat(FOLLOW_PAYLOAD_MAX_BYTES) };
    const res = await sendLiveActivity(r.deps, FOLLOW, "update", state, "5", NOW_MS);
    expect(res).toEqual({ outcome: "failed", reason: "payload-too-large", permanent: true, sentState: null });
    expect(r.apns.requests).toHaveLength(0);
    expect(r.calls).toEqual([]);
    expect(r.logs.map((e) => [e.classification, e.reason])).toEqual([["payload-too-large", "payload-too-large"]]);
    expect(nonZero(liveActivityCounters())).toEqual({ "update|failed": 1 });
    expectNoToken(r);
  });

  test("the metric moves exactly once per attempt, and failure lines are rate-limited per follow", async () => {
    const r = await rig();
    r.apns.script(
      TOKEN,
      { kind: "status", status: 200 },
      { kind: "status", status: 500 },
      { kind: "status", status: 500 },
      { kind: "status", status: 410, reason: "Unregistered" },
    );
    const events: AlertActivityEvent[] = ["update", "update", "update", "end"];
    for (const ev of events) await sendLiveActivity(r.deps, FOLLOW, ev, STATE, "5", NOW_MS);
    expect(nonZero(liveActivityCounters())).toEqual({ "update|sent": 1, "update|failed": 2, "end|dead_token": 1 });
    expect(r.logs).toHaveLength(1);
    expectNoToken(r);
  });
});
