// apps/web/tests/push/follows-differ.test.ts — the pure follow differ: status precedence, nudge overlays, presence
// (resolved only on a current, untrimmed list), hash-driven update/none/refresh decisions and lifetime ends.

import { describe, expect, test } from "bun:test";
import type { CycleState } from "@pulse/web-data/cycle";
import type { ActiveAlert, ActiveSilence, AlertActivityState, AlertsPayload } from "@pulse/web-data/wire";

import type { AckRecord } from "../../src/server/mutations/stores/ack-store.js";
import {
  activityStateFor,
  activityStateHash,
  alertPresence,
  decideFollow,
  resolvedStateFrom,
  type NudgeOverlay,
} from "../../src/server/push/follows/differ.js";
import type { FollowRecord } from "../../src/server/push/follows/store.js";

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
