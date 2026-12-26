// apps/web/tests/push/follows-differ.test.ts — the pure follow differ: status precedence, nudge overlays, presence
// (resolved only on a current, untrimmed list), hash-driven update/none/refresh decisions and lifetime ends. The
// scheduler section drives createFollowRuntime against the fake APNs over loopback TLS with a fake clock.

import { afterEach, beforeEach, describe, expect, spyOn, test } from "bun:test";
import { createPrivateKey } from "node:crypto";
import type { CycleState } from "@pulse/web-data/cycle";
import type { ActiveAlert, ActiveSilence, AlertActivityState, AlertsPayload } from "@pulse/web-data/wire";

import type { LogEvent } from "../../src/server/log.js";
import type { AppliedMutation } from "../../src/server/mutations/client-auth.js";
import type { AckRecord } from "../../src/server/mutations/stores/ack-store.js";
import { createApnsClient, type ApnsClient } from "../../src/server/push/apns/client.js";
import { createProviderTokenSigner } from "../../src/server/push/apns/jwt.js";
import type { ApnsSettings } from "../../src/server/push/config.js";
import { createDeliveryMonitor } from "../../src/server/push/dispatch/queue.js";
import { FOLLOW_DISMISS_SECONDS, FOLLOW_MAX_PER_DEVICE, FOLLOW_STALE_SECONDS } from "../../src/server/push/follows/constants.js";
import { bindFollowCascade, createFollowRuntime, type FollowRuntime } from "../../src/server/push/follows/index.js";
import {
  activityStateFor,
  activityStateHash,
  alertPresence,
  decideFollow,
  resolvedStateFrom,
  type NudgeOverlay,
} from "../../src/server/push/follows/differ.js";
import { createFollowStore, type FollowRecord, type FollowStore } from "../../src/server/push/follows/store.js";
import type { DeviceRecord } from "../../src/server/push/registry/schema.js";
import { createDeviceStore, type RegistryStore } from "../../src/server/push/registry/store.js";
import { hashCredential } from "../../src/server/push/secrets.js";
import { startFakeApns, type FakeApns, type FakeApnsRequest } from "./helpers/fake-apns.js";
import { createFakeClock, createFakeTimers, memoryPushFs, type FakeClock, type MemoryPushFs } from "./helpers/fakes.js";
import { createTestApnsKey } from "./helpers/keys.js";
import { createTestTls } from "./helpers/tls.js";

const FP = "00000000000000aa";
const OBSERVED_AT = "2026-11-01T01:00:00.000Z";
const NOW = Date.parse("2026-11-01T01:00:00.000Z");
const ENDS_AT = "2026-11-01T08:00:00.000Z";
const CAP = 1024;

function alert(overrides: Partial<ActiveAlert> = {}): ActiveAlert {
  return {
    fingerprint: FP,
    state: "firing",
    severity: "critical",
    name: "DiskFull",
    target: null,
    startsAt: "2026-11-01T00:00:00.000Z",
    labels: {},
    annotations: {},
    receivers: [],
    silencedBy: [],
    inhibitedBy: [],
    group: null,
    historyRef: { queryId: "alerts.firing", target: null },
    ...overrides,
  } as unknown as ActiveAlert;
}

function silence(id: string, endsAt: string, state: ActiveSilence["state"] = "active"): ActiveSilence {
  return {
    id,
    matchers: [],
    createdBy: "ops",
    comment: "",
    startsAt: "2026-11-01T00:00:00.000Z",
    endsAt,
    state,
  } as unknown as ActiveSilence;
}

function payload(
  alerts: readonly ActiveAlert[],
  opts: { state?: string; silences?: readonly ActiveSilence[] } = {},
): AlertsPayload {
  return {
    generatedAt: OBSERVED_AT,
    alertmanager: { state: opts.state ?? "current", source: "alertmanager", lastGoodAt: OBSERVED_AT, message: null },
    vmalert: { state: "current", source: "vmalert", lastGoodAt: OBSERVED_AT, message: null },
    alerts,
    rules: [],
    silences: opts.silences ?? [],
  } as unknown as AlertsPayload;
}

function cycle(alerts: AlertsPayload): CycleState {
  return {
    observation: { generation: 1, seq: 1, observedAt: OBSERVED_AT, appVersion: "test", sources: {} },
    alerts: { value: alerts },
  } as unknown as CycleState;
}

function follow(overrides: Partial<FollowRecord> = {}): FollowRecord {
  return {
    deviceId: "dev_Test0000001",
    fingerprint: FP,
    activityToken: "0".repeat(64),
    environment: "sandbox",
    startedAt: "2026-11-01T00:00:00.000Z",
    endsAt: ENDS_AT,
    lastSentHash: null,
    lastSentAt: null,
    lastState: null,
    ...overrides,
  };
}

const ACK: AckRecord = {
  actor: { subject: "sub-1", displayName: "Alex" },
  at: "2026-11-01T00:30:00.000Z",
  note: "",
} as AckRecord;

function firingState(overrides: Partial<AlertActivityState> = {}): AlertActivityState {
  return { ...activityStateFor(alert(), [], null), ...overrides };
}

describe("activityStateFor: status precedence", () => {
  test("a plain firing alert is firing with no ack or silence", () => {
    const s = activityStateFor(alert(), [], null);
    expect(s).toEqual({
      status: "firing",
      name: "DiskFull",
      severity: "critical",
      target: null,
      startsAt: "2026-11-01T00:00:00.000Z",
      ackBy: null,
      ackAt: null,
      silencedUntil: null,
      resolvedAt: null,
    });
  });

  test("inhibited shows as firing", () => {
    expect(activityStateFor(alert({ state: "inhibited" }), [], null).status).toBe("firing");
  });

  test("an acked alert is acknowledged", () => {
    const s = activityStateFor(alert({ ack: { by: "Sam", at: "2026-11-01T00:10:00.000Z", note: "" } }), [], null);
    expect(s.status).toBe("acknowledged");
    expect(s.ackBy).toBe("Sam");
    expect(s.ackAt).toBe("2026-11-01T00:10:00.000Z");
  });

  test("ack under silence is silenced, ack fields still filled", () => {
    const s = activityStateFor(
      alert({
        state: "silenced",
        silencedBy: ["s1"],
        ack: { by: "Sam", at: "2026-11-01T00:10:00.000Z", note: "" },
      }),
      [silence("s1", "2026-11-01T03:00:00.000Z")],
      null,
    );
    expect(s.status).toBe("silenced");
    expect(s.ackBy).toBe("Sam");
    expect(s.silencedUntil).toBe("2026-11-01T03:00:00.000Z");
  });

  test("a pending silence is ignored and the max active endsAt is chosen", () => {
    const s = activityStateFor(
      alert({ state: "silenced", silencedBy: ["s1", "s2", "s3", "s4"] }),
      [
        silence("s1", "2026-11-01T03:00:00.000Z"),
        silence("s2", "2026-11-01T05:00:00.000Z"),
        silence("s3", "2026-11-01T09:00:00.000Z", "pending"),
        silence("s4", "2026-11-01T04:00:00.000Z"),
        silence("other", "2026-11-01T10:00:00.000Z"),
      ],
      null,
    );
    expect(s.silencedUntil).toBe("2026-11-01T05:00:00.000Z");
  });

  test("only a pending silence: silencedUntil is null", () => {
    const s = activityStateFor(
      alert({ silencedBy: ["s3"] }),
      [silence("s3", "2026-11-01T09:00:00.000Z", "pending")],
      null,
    );
    expect(s.silencedUntil).toBeNull();
    expect(s.status).toBe("firing");
  });
});

describe("activityStateFor: nudge overlay", () => {
  const cycleAck = { by: "Sam", at: "2026-11-01T00:10:00.000Z", note: "" };

  test("overlay ack as an AckRecord replaces the cycle's ack", () => {
    const overlay: NudgeOverlay = { ack: ACK, silence: null };
    const s = activityStateFor(alert({ ack: cycleAck }), [], overlay);
    expect(s.status).toBe("acknowledged");
    expect(s.ackBy).toBe("Alex");
    expect(s.ackAt).toBe("2026-11-01T00:30:00.000Z");
  });

  test("overlay ack null clears the cycle's ack", () => {
    const s = activityStateFor(alert({ ack: cycleAck }), [], { ack: null, silence: null });
    expect(s.status).toBe("firing");
    expect(s.ackBy).toBeNull();
    expect(s.ackAt).toBeNull();
  });

  test("overlay ack undefined keeps the cycle's ack", () => {
    const s = activityStateFor(alert({ ack: cycleAck }), [], { ack: undefined, silence: null });
    expect(s.status).toBe("acknowledged");
    expect(s.ackBy).toBe("Sam");
  });

  test("a created-silence overlay gives silenced with its endsAt", () => {
    const s = activityStateFor(alert(), [], { ack: undefined, silence: { id: "new", endsAt: "2026-11-01T06:00:00.000Z" } });
    expect(s.status).toBe("silenced");
    expect(s.silencedUntil).toBe("2026-11-01T06:00:00.000Z");
  });

  test("the overlay silence competes with the cycle's silences for the max endsAt", () => {
    const s = activityStateFor(
      alert({ state: "silenced", silencedBy: ["s1"] }),
      [silence("s1", "2026-11-01T07:00:00.000Z")],
      { ack: undefined, silence: { id: "new", endsAt: "2026-11-01T06:00:00.000Z" } },
    );
    expect(s.silencedUntil).toBe("2026-11-01T07:00:00.000Z");
  });
});

describe("alertPresence", () => {
  test("present when listed", () => {
    const a = alert();
    expect(alertPresence(payload([a]), FP, CAP)).toEqual({ kind: "present", alert: a });
  });

  test("resolved only when current and under the cap", () => {
    expect(alertPresence(payload([]), FP, CAP)).toEqual({ kind: "resolved" });
  });

  test("unknown when alertmanager is not current", () => {
    expect(alertPresence(payload([], { state: "stale" }), FP, CAP)).toEqual({ kind: "unknown" });
    expect(alertPresence(payload([], { state: "unavailable" }), FP, CAP)).toEqual({ kind: "unknown" });
  });

  test("unknown when the list is at the cap", () => {
    const others = [alert({ fingerprint: "1" }), alert({ fingerprint: "2" })];
    expect(alertPresence(payload(others), FP, 2)).toEqual({ kind: "unknown" });
    expect(alertPresence(payload(others), FP, 3)).toEqual({ kind: "resolved" });
  });
});

describe("resolvedStateFrom", () => {
  test("null when nothing was sent", () => {
    expect(resolvedStateFrom(null, OBSERVED_AT)).toBeNull();
  });

  test("marks the last state resolved at the given time", () => {
    const last = firingState({ ackBy: "Sam", ackAt: "2026-11-01T00:10:00.000Z", status: "acknowledged" });
    expect(resolvedStateFrom(last, OBSERVED_AT)).toEqual({ ...last, status: "resolved", resolvedAt: OBSERVED_AT });
  });
});

describe("activityStateHash", () => {
  test("field-order independent", () => {
    const a = firingState();
    const reordered = Object.fromEntries(Object.entries(a).reverse()) as unknown as AlertActivityState;
    expect(Object.keys(reordered)).not.toEqual(Object.keys(a));
    expect(activityStateHash(reordered)).toBe(activityStateHash(a));
    expect(activityStateHash(a)).toMatch(/^[0-9a-f]{64}$/);
  });

  test("different states hash differently", () => {
    expect(activityStateHash(firingState())).not.toBe(activityStateHash(firingState({ status: "silenced" })));
  });
});

describe("decideFollow", () => {
  const firing = firingState();
  const firingHash = activityStateHash(firing);

  test("first send is an update at priority 10", () => {
    const d = decideFollow(follow(), cycle(payload([alert()])), null, NOW);
    expect(d).toEqual({ kind: "update", state: firing, hash: firingHash, priority: "10" });
  });

  test("an unchanged hash is none", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    expect(decideFollow(f, cycle(payload([alert()])), null, NOW + 60_000)).toEqual({ kind: "none" });
  });

  test("a status change is an update at priority 10", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    const acked = alert({ ack: { by: "Sam", at: "2026-11-01T00:10:00.000Z", note: "" } });
    const d = decideFollow(f, cycle(payload([acked])), null, NOW);
    expect(d.kind).toBe("update");
    if (d.kind !== "update") return;
    expect(d.priority).toBe("10");
    expect(d.state.status).toBe("acknowledged");
    expect(d.hash).toBe(activityStateHash(d.state));
  });

  test("a change without a status change is an update at priority 5", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    const d = decideFollow(f, cycle(payload([alert({ severity: "warning" })])), null, NOW);
    expect(d.kind).toBe("update");
    if (d.kind !== "update") return;
    expect(d.priority).toBe("5");
    expect(d.state.severity).toBe("warning");
  });

  test("an unchanged state is refreshed at priority 5 once 13 minutes have passed since lastSentAt", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    const c = cycle(payload([alert()]));
    expect(decideFollow(f, c, null, NOW + 13 * 60_000 - 1)).toEqual({ kind: "none" });
    expect(decideFollow(f, c, null, NOW + 13 * 60_000)).toEqual({
      kind: "update",
      state: firing,
      hash: firingHash,
      priority: "5",
    });
  });

  test("an unchanged state is not refreshed while Alertmanager is not current; a changed state still goes out", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    const due = NOW + 13 * 60_000;
    const frozen = cycle(payload([alert()], { state: "stale" }));
    expect(decideFollow(f, frozen, null, due)).toEqual({ kind: "skip", why: "alerts-not-current" });
    expect(decideFollow(f, frozen, null, due + 3_600_000)).toEqual({ kind: "skip", why: "alerts-not-current" });

    const acked = decideFollow(f, frozen, { ack: ACK, silence: null }, due);
    expect(acked).toMatchObject({ kind: "update", priority: "10", state: { status: "acknowledged" } });

    // Recovery resumes refreshes.
    expect(decideFollow(f, cycle(payload([alert()])), null, due)).toMatchObject({ kind: "update", priority: "5" });
  });

  test("an overlay is applied to the decision", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    const d = decideFollow(f, cycle(payload([alert()])), { ack: ACK, silence: null }, NOW);
    expect(d.kind).toBe("update");
    if (d.kind !== "update") return;
    expect(d.priority).toBe("10");
    expect(d.state.ackBy).toBe("Alex");
  });

  test("absent from a current list ends the follow as resolved", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    const d = decideFollow(f, cycle(payload([])), null, NOW);
    const state = { ...firing, status: "resolved", resolvedAt: OBSERVED_AT } as AlertActivityState;
    expect(d).toEqual({ kind: "end", state, hash: activityStateHash(state), why: "resolved" });
  });

  test("resolved with nothing ever sent is a drop", () => {
    expect(decideFollow(follow(), cycle(payload([])), null, NOW)).toEqual({ kind: "drop", why: "lifetime-no-state" });
  });

  test("absent from a stale list is skip", () => {
    const f = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });
    expect(decideFollow(f, cycle(payload([], { state: "stale" })), null, NOW)).toEqual({
      kind: "skip",
      why: "alerts-not-current",
    });
  });

  describe("lifetime", () => {
    const at = Date.parse(ENDS_AT);
    const sent = follow({ lastSentHash: firingHash, lastSentAt: OBSERVED_AT, lastState: firing });

    test("present: end at exactly endsAt with the current state, not a millisecond before", () => {
      const c = cycle(payload([alert()]));
      expect(decideFollow(sent, c, null, at - 1).kind).not.toBe("end");
      expect(decideFollow(sent, c, null, at)).toEqual({
        kind: "end",
        state: firing,
        hash: firingHash,
        why: "lifetime",
      });
    });

    test("present but never sent still ends with the current state", () => {
      const d = decideFollow(follow(), cycle(payload([alert()])), null, at);
      expect(d).toEqual({ kind: "end", state: firing, hash: firingHash, why: "lifetime" });
    });

    test("resolved: end at exactly endsAt with the resolved state", () => {
      const state = { ...firing, status: "resolved", resolvedAt: OBSERVED_AT } as AlertActivityState;
      expect(decideFollow(sent, cycle(payload([])), null, at)).toEqual({
        kind: "end",
        state,
        hash: activityStateHash(state),
        why: "lifetime",
      });
    });

    test("unknown: end at exactly endsAt with the last state", () => {
      expect(decideFollow(sent, cycle(payload([], { state: "stale" })), null, at)).toEqual({
        kind: "end",
        state: firing,
        hash: firingHash,
        why: "lifetime",
      });
    });

    test("drop when nothing was ever sent (resolved and unknown)", () => {
      const drop = { kind: "drop", why: "lifetime-no-state" } as const;
      expect(decideFollow(follow(), cycle(payload([])), null, at)).toEqual(drop);
      expect(decideFollow(follow(), cycle(payload([], { state: "stale" })), null, at)).toEqual(drop);
    });
  });
});

// ---------------------------------------------------------------------------------------------------------------
// Scheduler: createFollowRuntime
// ---------------------------------------------------------------------------------------------------------------

const tls = createTestTls();
const SCHED_TOPIC = "com.example.pulse";
const SCHED_DEVICE = "dev_AAAAAAAAAAA";
const FP_2 = "00000000000000bb";
const TOKEN_A = "0".repeat(64);
const TOKEN_B = `${"0".repeat(63)}1`;

interface Gate {
  /** Resolves when a send reaches the gate. */
  readonly entered: Promise<void>;
  /** Let the held send through. */
  release(): void;
  /** Resolves when the held send has its answer. */
  readonly done: Promise<void>;
}

function deferred(): { promise: Promise<void>; resolve: () => void } {
  let resolve!: () => void;
  const promise = new Promise<void>((r) => {
    resolve = r;
  });
  return { promise, resolve };
}

describe.skipIf(tls === null)("createFollowRuntime against the fake APNs (requires openssl)", () => {
  const providerKey = createTestApnsKey();
  const settings: ApnsSettings = Object.freeze({
    key: createPrivateKey(providerKey.pem),
    keyId: "ABC123DEFG",
    teamId: "TEAM456XYZ",
    topic: SCHED_TOPIC,
  });

  let fake: FakeApns | undefined;
  let client: ApnsClient | undefined;
  let runtime: FollowRuntime | undefined;
  let consoleSpy: ReturnType<typeof spyOn> | undefined;

  beforeEach(() => {
    consoleSpy = spyOn(console, "log").mockImplementation(() => {});
  });

  afterEach(async () => {
    await runtime?.close();
    runtime = undefined;
    await client?.close();
    client = undefined;
    await fake?.close();
    fake = undefined;
    consoleSpy?.mockRestore();
  });

  interface Sched {
    readonly apns: FakeApns;
    readonly clock: FakeClock;
    readonly store: FollowStore;
    readonly registry: RegistryStore;
    readonly runtime: FollowRuntime;
    readonly logs: LogEvent[];
    /** Holds only follows.json, so its writes can fail while registry writes succeed. */
    readonly followsFs: MemoryPushFs;
    /** Hold the next APNs send until released. */
    hold(): Gate;
  }

  function deviceRecord(): DeviceRecord {
    return {
      id: SCHED_DEVICE,
      displayName: "Example iPhone",
      credentialHash: hashCredential("A".repeat(43)),
      apnsToken: "0".repeat(64),
      environment: "sandbox",
      preferences: { critical: true, warning: true, info: true },
      pairedAt: "2026-10-31T00:00:00.000Z",
      seenAt: "2026-10-31T00:00:00.000Z",
      lastDelivery: null,
    };
  }

  async function sched(follows: readonly FollowRecord[]): Promise<Sched> {
    if (tls === null) throw new Error("unreachable");
    const apns = await startFakeApns({ tls, providerPublicKey: providerKey.publicKey });
    fake = apns;
    const clock = createFakeClock(NOW);
    const timers = createFakeTimers(clock);
    const signer = createProviderTokenSigner(settings.key, settings.keyId, settings.teamId, clock);
    const real = createApnsClient(settings, signer, { origins: apns.origins, ca: apns.ca, clock, timers });
    client = real;
    let gate: { entered: () => void; open: Promise<void>; done: () => void } | null = null;
    const gated: ApnsClient = {
      async send(environment, token, request) {
        const g = gate;
        gate = null;
        if (g !== null) {
          g.entered();
          await g.open;
        }
        const res = await real.send(environment, token, request);
        g?.done();
        return res;
      },
      close: () => real.close(),
    };

    const fs = memoryPushFs();
    fs.seed("/data/push/devices.json", JSON.stringify({ formatVersion: 1, devices: [deviceRecord()] }));
    const registry = await createDeviceStore("/data/push/devices.json", {
      clock,
      timers,
      readFile: fs.storeReadFile,
      writeFile: fs.storeWriteFile,
    });
    const followsFs = memoryPushFs();
    followsFs.seed("/data/push/follows.json", JSON.stringify({ formatVersion: 1, follows: [] }));
    const store = await createFollowStore("/data/push/follows.json", {
      clock,
      knownDeviceIds: new Set([SCHED_DEVICE]),
      maxTotal: 60,
      readFile: followsFs.storeReadFile,
      writeFile: followsFs.storeWriteFile,
      rename: followsFs.rename,
    });
    for (const f of follows) {
      const r = await store.upsert({ ...f, deviceId: SCHED_DEVICE }, FOLLOW_MAX_PER_DEVICE);
      expect(r).toMatchObject({ kind: "created" });
    }
    const logs: LogEvent[] = [];
    runtime = createFollowRuntime({
      store,
      registry,
      apns: gated,
      monitor: createDeliveryMonitor({ clock, log: (e) => logs.push(e) }),
      topic: SCHED_TOPIC,
      clock,
      log: (e) => logs.push(e),
    });
    return {
      apns,
      clock,
      store,
      registry,
      runtime,
      logs,
      followsFs,
      hold() {
        const entered = deferred();
        const open = deferred();
        const done = deferred();
        gate = { entered: entered.resolve, open: open.promise, done: done.resolve };
        return { entered: entered.promise, release: open.resolve, done: done.promise };
      },
    };
  }

  let seq = 0;
  /** A current cycle with a fresh, increasing seq, whose Alertmanager reads began at `readAtMs`. */
  function cycleOf(alerts: readonly ActiveAlert[], readAtMs = NOW, silences: readonly ActiveSilence[] = []): CycleState {
    seq += 1;
    const at = new Date(readAtMs).toISOString();
    const source = { state: "current", lastAttemptAt: at, lastSuccess: at };
    const sources = { "alertmanager-alerts": source, "alertmanager-silences": source };
    return {
      observation: { generation: "g-test", seq, observedAt: OBSERVED_AT, appVersion: "test", sources },
      alerts: { value: payload(alerts, { silences }) },
    } as unknown as CycleState;
  }

  interface Aps {
    readonly timestamp: number;
    readonly event: string;
    readonly "content-state": AlertActivityState;
    readonly "stale-date": number;
    readonly "dismissal-date"?: number;
  }
  const apsOf = (r: FakeApnsRequest): Aps => (r.body as { aps: Aps }).aps;
  const toToken = (token: string) => (r: FakeApnsRequest) => r.path === `/3/device/${token}`;
  const removed = (s: Sched) =>
    s.logs.filter((e) => e.event === "push_follow_removed").map((e) => ({ fingerprint: e["fingerprint"], reason: e["reason"] }));

  test("a changed alert reaches APNs before the clock advances 10 s, and the sent state is committed", async () => {
    const s = await sched([follow()]);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    expect(s.clock.nowMs()).toBeLessThan(NOW + 10_000);
    expect(s.apns.requests).toHaveLength(1);
    const aps = apsOf(s.apns.requests[0]!);
    expect(aps.event).toBe("update");
    expect(aps["content-state"]).toEqual(firingState());
    expect(s.apns.requests[0]!.headers["apns-priority"]).toBe("10");
    const stored = s.store.get({ deviceId: SCHED_DEVICE, fingerprint: FP });
    expect(stored?.lastSentHash).toBe(activityStateHash(firingState()));
    expect(stored?.lastSentAt).toBe(new Date(NOW).toISOString());
    expect(s.runtime.count()).toBe(1);

    // An unchanged cycle sends nothing.
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(1);
  });

  test("two triggers during an in-flight send produce exactly one further send with the newest state", async () => {
    const s = await sched([follow()]);
    const gate = s.hold();
    s.runtime.onCycle(cycleOf([alert()]));
    await gate.entered;
    s.clock.advance(1000);
    s.runtime.onCycle(cycleOf([alert({ severity: "warning" })]));
    s.clock.advance(1000);
    s.runtime.onCycle(cycleOf([alert({ severity: "info" })]));
    gate.release();
    await s.runtime.settled();

    expect(s.apns.requests).toHaveLength(2);
    expect(apsOf(s.apns.requests[0]!)["content-state"].severity).toBe("critical");
    expect(apsOf(s.apns.requests[1]!)["content-state"].severity).toBe("info");
    const stamps = s.apns.requests.map((r) => apsOf(r).timestamp);
    expect(stamps[1]!).toBeGreaterThan(stamps[0]!);
  });

  test("an older cycle queued behind a newer one does not win", async () => {
    const s = await sched([follow()]);
    const gate = s.hold();
    const first = cycleOf([alert()]);
    s.runtime.onCycle(first);
    await gate.entered;
    const newer = cycleOf([alert({ severity: "info" })]);
    const older = { ...first, observation: { ...first.observation, seq: 0 } } as CycleState;
    s.runtime.onCycle(newer);
    s.runtime.onCycle(older);
    gate.release();
    await s.runtime.settled();
    expect(s.apns.requests.map((r) => apsOf(r)["content-state"].severity)).toEqual(["critical", "info"]);
  });

  test("an ack.set nudge sends acknowledged with ackBy before the next cycle; expire and null nudges send nothing", async () => {
    const s = await sched([follow()]);
    let ack: AckRecord | undefined;
    s.runtime.attachAckLookup((fp) => (fp === FP ? ack : undefined));
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(1);

    ack = ACK;
    s.clock.advance(1000);
    s.runtime.nudge({ action: "ack.set", fingerprint: FP, silence: null } as AppliedMutation);
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(2);
    const state = apsOf(s.apns.requests[1]!)["content-state"];
    expect(state.status).toBe("acknowledged");
    expect(state.ackBy).toBe(ACK.actor.displayName);

    s.runtime.nudge({ action: "silence.expire", fingerprint: FP, silence: null } as AppliedMutation);
    s.runtime.nudge({ action: "silence.create", fingerprint: null, silence: { id: "s-1", endsAt: ENDS_AT } } as AppliedMutation);
    s.runtime.nudge({ action: "ack.remove", fingerprint: null, silence: null } as AppliedMutation);
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(2);
  });

  test("a resolved alert sends end with status resolved and a dismissal-date, then the follow is gone", async () => {
    const s = await sched([follow()]);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();

    s.clock.advance(5000);
    s.runtime.onCycle(cycleOf([]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(2);
    const aps = apsOf(s.apns.requests[1]!);
    expect(aps.event).toBe("end");
    expect(aps["content-state"].status).toBe("resolved");
    expect(aps["dismissal-date"]).toBe(aps.timestamp + FOLLOW_DISMISS_SECONDS);
    expect(aps["stale-date"]).toBe(aps.timestamp + FOLLOW_STALE_SECONDS);
    expect(s.store.get({ deviceId: SCHED_DEVICE, fingerprint: FP })).toBeUndefined();
    expect(s.runtime.count()).toBe(0);
    expect(removed(s)).toEqual([{ fingerprint: FP, reason: "resolved" }]);

    s.runtime.onCycle(cycleOf([]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(2);
  });

  test("a transient-failing end is retried on the next triggers and dropped after 3 failures", async () => {
    const s = await sched([follow()]);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    const failure = { kind: "status", status: 500, reason: "InternalServerError" } as const;
    s.apns.script(TOKEN_A, failure, failure, failure);

    for (let attempt = 1; attempt <= 3; attempt++) {
      s.clock.advance(1000);
      s.runtime.onCycle(cycleOf([]));
      await s.runtime.settled();
      const ends = s.apns.requests.filter((r) => apsOf(r).event === "end");
      expect(ends).toHaveLength(attempt);
      const present = s.store.get({ deviceId: SCHED_DEVICE, fingerprint: FP }) !== undefined;
      expect(present).toBe(attempt < 3);
    }
    expect(removed(s)).toEqual([{ fingerprint: FP, reason: "end-failed" }]);
  });

  test("410 Unregistered on an update removes only that follow; the device and its other follows remain", async () => {
    const s = await sched([follow(), follow({ fingerprint: FP_2, activityToken: TOKEN_B })]);
    s.apns.script(TOKEN_A, { kind: "status", status: 410, reason: "Unregistered" });
    s.runtime.onCycle(cycleOf([alert(), alert({ fingerprint: FP_2, name: "CpuHigh" })]));
    await s.runtime.settled();

    expect(s.apns.requests.filter(toToken(TOKEN_A))).toHaveLength(1);
    expect(s.apns.requests.filter(toToken(TOKEN_B))).toHaveLength(1);
    expect(s.store.get({ deviceId: SCHED_DEVICE, fingerprint: FP })).toBeUndefined();
    expect(s.store.get({ deviceId: SCHED_DEVICE, fingerprint: FP_2 })?.lastSentHash).not.toBeNull();
    expect(s.registry.list().map((d) => d.id)).toEqual([SCHED_DEVICE]);
    expect(removed(s)).toEqual([{ fingerprint: FP, reason: "dead-token" }]);
  });

  test("an end at the lifetime limit is stale at once, because nothing will update it again", async () => {
    const s = await sched([follow()]);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    s.clock.set(Date.parse(ENDS_AT));
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();

    const aps = apsOf(s.apns.requests[1]!);
    expect(aps.event).toBe("end");
    expect(aps["content-state"].status).toBe("firing");
    expect(aps["stale-date"]).toBe(aps.timestamp);
    expect(aps["dismissal-date"]).toBe(aps.timestamp + FOLLOW_DISMISS_SECONDS);
    expect(removed(s)).toEqual([{ fingerprint: FP, reason: "lifetime" }]);
  });

  const DISK_FULL = { code: "ENOSPC" } as const;
  const KEY = { deviceId: SCHED_DEVICE, fingerprint: FP };

  test("a removed device gets no more pushes when its cascade could not be written; the follow goes once writes recover", async () => {
    const s = await sched([follow()]);
    bindFollowCascade(s.registry, s.store, (e) => s.logs.push(e));
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();

    s.followsFs.failAlways("storeWrite", DISK_FULL);
    const revoked = await s.registry.mutate(() => ({ kind: "commit", devices: [], result: null }), "revoked");
    expect(revoked.ok).toBe(true);
    s.runtime.onCycle(cycleOf([alert({ severity: "warning" })]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(1);
    expect(s.store.get(KEY)).toBeDefined();
    expect(s.logs).toContainEqual({ event: "push_internal_error", ok: false, route: "follows.onRemoved" });

    s.followsFs.failAlways("storeWrite", null);
    s.runtime.onCycle(cycleOf([alert({ severity: "info" })]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(1);
    expect(s.store.get(KEY)).toBeUndefined();
    expect(removed(s)).toEqual([{ fingerprint: FP, reason: "device-removed" }]);
  });

  const SILENCE_ENDS = "2026-11-01T03:00:00.000Z";
  const silenceCreated = (endsAt = SILENCE_ENDS): AppliedMutation =>
    ({ action: "silence.create", fingerprint: FP, silence: { id: "s-1", endsAt } }) as AppliedMutation;
  const statuses = (s: Sched) => s.apns.requests.map((r) => apsOf(r)["content-state"].status);

  test("a created silence survives a cycle that began reading before it, and yields to one that began after", async () => {
    const s = await sched([follow()]);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();

    s.clock.advance(5000);
    s.runtime.nudge(silenceCreated());
    await s.runtime.settled();
    s.clock.advance(1000);
    // Published after the write, but its reads began before it.
    s.runtime.onCycle(cycleOf([alert()], NOW + 4000));
    await s.runtime.settled();
    expect(statuses(s)).toEqual(["firing", "silenced"]);

    // A later read that shows no silence is the truth: it was expired meanwhile.
    s.clock.advance(10_000);
    s.runtime.onCycle(cycleOf([alert()], NOW + 14_000));
    await s.runtime.settled();
    expect(statuses(s)).toEqual(["firing", "silenced", "firing"]);
  });

  test("an acknowledgement in the same cycle keeps the silence created just before it", async () => {
    const s = await sched([follow()]);
    s.runtime.attachAckLookup(() => ACK);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    s.clock.advance(1000);
    s.runtime.nudge(silenceCreated());
    s.runtime.nudge({ action: "ack.set", fingerprint: FP, silence: null } as AppliedMutation);
    await s.runtime.settled();
    const last = apsOf(s.apns.requests.at(-1)!)["content-state"];
    expect(last).toMatchObject({ status: "silenced", silencedUntil: SILENCE_ENDS, ackBy: ACK.actor.displayName });
  });

  test("a created silence is forgotten with its follow, and once it has ended", async () => {
    const s = await sched([follow()]);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    s.runtime.nudge(silenceCreated(new Date(NOW + 60_000).toISOString()));
    await s.runtime.settled();
    s.clock.advance(60_000);
    s.runtime.onCycle(cycleOf([alert()], NOW - 1));
    await s.runtime.settled();
    expect(statuses(s)).toEqual(["firing", "silenced", "firing"]);

    s.runtime.nudge(silenceCreated());
    await s.runtime.settled();
    expect((await s.runtime.handlers.unfollow(SCHED_DEVICE, FP)).status).toBe(204);
    const body = { activityToken: TOKEN_B, startedAt: new Date(NOW).toISOString() };
    expect((await s.runtime.handlers.follow(SCHED_DEVICE, FP, body)).status).toBe(200);
    await s.runtime.settled();
    expect(statuses(s)).toEqual(["firing", "silenced", "firing", "silenced", "firing"]);
  });

  test("an accepted push is not repeated each cycle while follows.json cannot be written", async () => {
    const s = await sched([follow()]);
    s.followsFs.failAlways("storeWrite", DISK_FULL);
    for (let i = 0; i < 3; i++) {
      s.runtime.onCycle(cycleOf([alert()]));
      await s.runtime.settled();
      s.clock.advance(10_000);
    }
    expect(s.apns.requests).toHaveLength(1);

    // The periodic refresh still runs, and a resolution still builds on the state that was shown.
    s.clock.advance(13 * 60_000);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(2);
    for (let i = 0; i < 3; i++) {
      s.runtime.onCycle(cycleOf([]));
      await s.runtime.settled();
    }
    expect(statuses(s)).toEqual(["firing", "firing", "resolved"]);

    // The accepted end is not repeated either; the follow goes once writes recover.
    s.followsFs.failAlways("storeWrite", null);
    s.runtime.onCycle(cycleOf([]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(3);
    expect(removed(s)).toEqual([{ fingerprint: FP, reason: "resolved" }]);
  });

  test("a state shortened to fit the payload limit is sent once, not every cycle", async () => {
    const s = await sched([follow()]);
    const long = alert({ name: "N".repeat(6_000) });
    for (let i = 0; i < 3; i++) {
      s.runtime.onCycle(cycleOf([long]));
      await s.runtime.settled();
      s.clock.advance(10_000);
    }
    expect(s.apns.requests).toHaveLength(1);
  });

  test("a new token is sent to again even when the last accepted state could not be saved", async () => {
    const s = await sched([follow()]);
    s.followsFs.failNext("storeWrite", DISK_FULL);
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    const body = { activityToken: TOKEN_B, startedAt: new Date(NOW).toISOString() };
    expect((await s.runtime.handlers.follow(SCHED_DEVICE, FP, body)).status).toBe(200);
    await s.runtime.settled();
    expect(s.apns.requests.filter(toToken(TOKEN_B))).toHaveLength(1);
  });

  test("a permanent refusal is not repeated until the state or the token changes", async () => {
    const s = await sched([follow()]);
    const refusal = { kind: "status", status: 400, reason: "BadDeviceToken" } as const;
    s.apns.script(TOKEN_A, refusal, refusal, refusal, refusal);
    for (let i = 0; i < 3; i++) {
      s.runtime.onCycle(cycleOf([alert()]));
      await s.runtime.settled();
    }
    expect(s.apns.requests).toHaveLength(1);

    const changed = cycleOf([alert({ severity: "warning" })]);
    s.runtime.onCycle(changed);
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(2);

    // A re-PUT earns a new attempt, with the same token or another.
    const put = async (activityToken: string) => {
      const body = { activityToken, startedAt: new Date(NOW + 1000).toISOString() };
      expect((await s.runtime.handlers.follow(SCHED_DEVICE, FP, body)).status).toBe(200);
      await s.runtime.settled();
    };
    await put(TOKEN_A);
    expect(s.apns.requests).toHaveLength(3);
    await put(TOKEN_B);
    expect(s.apns.requests.filter(toToken(TOKEN_B))).toHaveLength(1);
    expect(s.store.get(KEY)?.lastSentHash).not.toBeNull();
  });

  test("a transient refusal is retried on the next cycle", async () => {
    const s = await sched([follow()]);
    s.apns.script(TOKEN_A, { kind: "status", status: 500, reason: "InternalServerError" });
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    s.runtime.onCycle(cycleOf([alert()]));
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(2);
    expect(s.store.get(KEY)?.lastSentHash).not.toBeNull();
  });

  test("close() resolves after in-flight sends, and no send starts afterwards", async () => {
    const s = await sched([follow()]);
    const gate = s.hold();
    s.runtime.onCycle(cycleOf([alert()]));
    await gate.entered;
    s.runtime.onCycle(cycleOf([alert({ severity: "info" })]));

    let answered = false;
    void gate.done.then(() => {
      answered = true;
    });
    const closing = s.runtime.close();
    expect(s.runtime.close()).toBe(closing);
    gate.release();
    await closing;
    expect(answered).toBe(true);
    expect(s.apns.requests).toHaveLength(1);

    s.runtime.onCycle(cycleOf([alert({ severity: "warning" })]));
    s.runtime.nudge({ action: "ack.set", fingerprint: FP, silence: null } as AppliedMutation);
    await s.runtime.settled();
    expect(s.apns.requests).toHaveLength(1);
  });
});
