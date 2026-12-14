// apps/web/tests/push/follows-store.test.ts — the persisted follow store: atomic canonical writes, per-device and
// total bounds, load quarantine, pruning of unknown devices, sticky write failure, cascade removal, and the
// token-guarded markSent/remove.

import { afterEach, beforeEach, describe, expect, spyOn, test, type Mock } from "bun:test";
import { mkdtemp, readFile, rm, stat } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { canonicalJson } from "@pulse/web-data/cycle";
import type { AlertActivityState } from "@pulse/web-data/wire";

import { FOLLOWS_FILE_MAX_BYTES, FOLLOW_MAX_PER_DEVICE } from "../../src/server/push/follows/constants.js";
import {
  createFollowStore,
  type FollowKey,
  type FollowRecord,
  type FollowStore,
  type FollowStoreDeps,
} from "../../src/server/push/follows/store.js";
import type { ApnsClient, ApnsResult } from "../../src/server/push/apns/client.js";
import { PUSH_LIMITS } from "../../src/server/push/constants.js";
import { createDeliveryMonitor, createDeviceQueues } from "../../src/server/push/dispatch/queue.js";
import { bindFollowCascade } from "../../src/server/push/follows/index.js";
import { handleRegisterDevice, handleRemoveSelf } from "../../src/server/push/handlers/device.js";
import { handleRevokeDevice } from "../../src/server/push/handlers/devices.js";
import type { PushHandlerDeps } from "../../src/server/push/handlers/redeem.js";
import { createNotifiedMemory } from "../../src/server/push/memory.js";
import type { PairingService } from "../../src/server/push/pairing.js";
import { planDeliveries } from "../../src/server/push/plan.js";
import type { DeviceRecord, DeviceRemovalReason } from "../../src/server/push/registry/schema.js";
import { createDeviceStore, type RegistryStore } from "../../src/server/push/registry/store.js";
import { createSweep } from "../../src/server/push/sweep.js";
import { amAlert, amNotification } from "./helpers/am-fixtures.js";
import { createFakeClock, createFakeTimers, memoryPushFs, type FakeClock, type MemoryPushFs } from "./helpers/fakes.js";

const PATH = "/data/push/follows.json";
const START = Date.parse("2026-11-01T00:00:00.000Z");
const TOKEN_A = "0".repeat(64);
const TOKEN_B = "0".repeat(66);
const DEV_1 = "dev_Test0000001";
const DEV_2 = "dev_Test0000002";
const DEV_GONE = "dev_Test000gone";

function fp(n: number): string {
  return n.toString(16).padStart(16, "0");
}

function follow(deviceId: string, n: number, overrides: Partial<FollowRecord> = {}): FollowRecord {
  return {
    deviceId,
    fingerprint: fp(n),
    activityToken: TOKEN_A,
    environment: "sandbox",
    startedAt: "2026-11-01T00:00:00.000Z",
    endsAt: "2026-11-01T08:00:00.000Z",
    lastSentHash: null,
    lastSentAt: null,
    lastState: null,
    ...overrides,
  };
}

const STATE: AlertActivityState = {
  status: "firing",
  name: "HostDown",
  severity: "critical",
  target: { kind: "host", id: "host-1.example.com" },
  startsAt: "2026-11-01T00:00:00.000Z",
  ackBy: null,
  ackAt: null,
  silencedUntil: null,
  resolvedAt: null,
};
const HASH = "a".repeat(64);

function fileText(follows: readonly unknown[], extra: Record<string, unknown> = {}): string {
  return JSON.stringify({ formatVersion: 1, follows, ...extra });
}

function canonicalText(follows: readonly FollowRecord[]): string {
  return new TextDecoder().decode(canonicalJson({ formatVersion: 1, follows }));
}

interface Rig {
  readonly fs: MemoryPushFs;
  readonly store: FollowStore;
}

async function rig(
  seed?: string | Uint8Array,
  opts: { known?: readonly string[]; maxTotal?: number; fs?: MemoryPushFs } = {},
): Promise<Rig> {
  const fs = opts.fs ?? memoryPushFs();
  if (seed !== undefined) fs.seed(PATH, seed);
  else fs.seed("/data/push/.keep", "");
  const deps: FollowStoreDeps = {
    clock: createFakeClock(START),
    knownDeviceIds: new Set(opts.known ?? [DEV_1, DEV_2]),
    maxTotal: opts.maxTotal ?? 300,
    readFile: fs.storeReadFile,
    writeFile: fs.storeWriteFile,
    rename: fs.rename,
  };
  return { fs, store: await createFollowStore(PATH, deps) };
}

function writes(fs: MemoryPushFs): number {
  return fs.calls.filter((c) => c === `storeWrite ${PATH}`).length;
}

let logSpy: Mock<typeof console.log>;

function events(): Array<Record<string, unknown>> {
  return logSpy.mock.calls.map((args) => JSON.parse(String(args[0])) as Record<string, unknown>);
}

function eventsNamed(name: string): Array<Record<string, unknown>> {
  return events().filter((e) => e.event === name);
}

beforeEach(() => {
  logSpy = spyOn(console, "log").mockImplementation(() => undefined);
});

afterEach(() => {
  logSpy.mockRestore();
});

describe("follow store: persistence", () => {
  test("a round trip writes canonicalJson({formatVersion: 1, follows}) with mode 0o600", async () => {
    const { fs, store } = await rig();
    expect(store.loadStatus).toBe("ok");
    expect(store.list()).toEqual([]);
    expect(writes(fs)).toBe(0);

    const result = await store.upsert(follow(DEV_1, 1), FOLLOW_MAX_PER_DEVICE);
    expect(result).toEqual({ ok: true, kind: "created", record: follow(DEV_1, 1) });
    expect(fs.text(PATH)).toBe(canonicalText([follow(DEV_1, 1)]));
    expect(fs.files.get(PATH)?.mode).toBe(0o600);
    expect(Object.isFrozen(store.list()[0])).toBe(true);

    const reloaded = await rig(fs.text(PATH), { fs });
    expect(reloaded.store.loadStatus).toBe("ok");
    expect(reloaded.store.list()).toEqual([follow(DEV_1, 1)]);
    expect(reloaded.store.get({ deviceId: DEV_1, fingerprint: fp(1) })).toEqual(follow(DEV_1, 1));
    expect(reloaded.store.forDevice(DEV_1)).toEqual([follow(DEV_1, 1)]);
    expect(reloaded.store.forDevice(DEV_2)).toEqual([]);
  });

  test("the default writer is the atomic writer: the real file is canonical JSON with mode 0600", async () => {
    const dir = await mkdtemp(join(tmpdir(), "pulse-follows-"));
    try {
      const path = join(dir, "follows.json");
      const store = await createFollowStore(path, {
        clock: createFakeClock(START),
        knownDeviceIds: new Set([DEV_1]),
        maxTotal: 300,
      });
      expect(store.loadStatus).toBe("ok");
      await store.upsert(follow(DEV_1, 1), FOLLOW_MAX_PER_DEVICE);
      expect(new TextDecoder().decode(await readFile(path))).toBe(canonicalText([follow(DEV_1, 1)]));
      expect((await stat(path)).mode & 0o777).toBe(0o600);
    } finally {
      await rm(dir, { recursive: true, force: true });
    }
  });

  test("a step that changes nothing writes nothing", async () => {
    const { fs, store } = await rig(fileText([follow(DEV_1, 1)]));
    expect(await store.remove({ deviceId: DEV_1, fingerprint: fp(9) })).toBe("not-found");
    expect(await store.removeDevice(DEV_2)).toBe(0);
    expect(await store.markSent({ deviceId: DEV_2, fingerprint: fp(1) }, TOKEN_A, STATE, HASH, "2026-11-01T00:01:00.000Z")).toBe(false);
    const same = await store.upsert(follow(DEV_1, 1), FOLLOW_MAX_PER_DEVICE);
    expect(same).toEqual({ ok: true, kind: "replaced", record: follow(DEV_1, 1) });
    expect(writes(fs)).toBe(0);
  });
});

describe("follow store: bounds", () => {
  test("a fourth fingerprint for a device is refused with limit; replacing an existing one is not", async () => {
    const { fs, store } = await rig();
    for (const n of [1, 2, 3]) {
      expect((await store.upsert(follow(DEV_1, n), FOLLOW_MAX_PER_DEVICE)).ok).toBe(true);
    }
    expect(await store.upsert(follow(DEV_1, 4), FOLLOW_MAX_PER_DEVICE)).toEqual({ ok: false, kind: "limit" });
    expect(store.forDevice(DEV_1)).toHaveLength(3);
    expect(writes(fs)).toBe(3);

    // Another device is unaffected.
    expect((await store.upsert(follow(DEV_2, 4), FOLLOW_MAX_PER_DEVICE)).ok).toBe(true);
  });

  test("a re-upsert replaces in place and resets lastSentHash, lastSentAt and lastState", async () => {
    const sent = follow(DEV_1, 2, { lastSentHash: HASH, lastSentAt: "2026-11-01T00:05:00.000Z", lastState: STATE });
    const { fs, store } = await rig(fileText([follow(DEV_1, 1), sent, follow(DEV_1, 3)]));
    const fresh = follow(DEV_1, 2, {
      activityToken: TOKEN_B,
      startedAt: "2026-11-01T01:00:00.000Z",
      endsAt: "2026-11-01T09:00:00.000Z",
      lastSentHash: HASH,
      lastSentAt: "2026-11-01T00:05:00.000Z",
      lastState: STATE,
    });
    const result = await store.upsert(fresh, FOLLOW_MAX_PER_DEVICE);
    const expected = { ...fresh, lastSentHash: null, lastSentAt: null, lastState: null };
    expect(result).toEqual({ ok: true, kind: "replaced", record: expected });
    expect(store.list().map((f) => f.fingerprint)).toEqual([fp(1), fp(2), fp(3)]);
    expect(store.get({ deviceId: DEV_1, fingerprint: fp(2) })).toEqual(expected);
    expect(fs.text(PATH)).toBe(canonicalText([follow(DEV_1, 1), expected, follow(DEV_1, 3)]));
  });

  test("a create that would exceed maxTotal is refused with limit", async () => {
    const { store } = await rig(fileText([follow(DEV_1, 1), follow(DEV_2, 2)]), { maxTotal: 2 });
    expect(await store.upsert(follow(DEV_1, 3), FOLLOW_MAX_PER_DEVICE)).toEqual({ ok: false, kind: "limit" });
    expect((await store.upsert(follow(DEV_1, 1, { activityToken: TOKEN_B }), FOLLOW_MAX_PER_DEVICE)).ok).toBe(true);
  });
});

describe("follow store: load quarantine", () => {
  const unknownKey = { ...follow(DEV_1, 1), extra: true };
  const cases: ReadonlyArray<readonly [string, string | Uint8Array, number?]> = [
    ["invalid JSON", "{not json"],
    ["invalid UTF-8", new Uint8Array([0x7b, 0xff, 0xfe, 0x7d])],
    ["an unknown record key", fileText([unknownKey])],
    ["an unknown top-level key", fileText([], { extra: 1 })],
    ["a duplicate (deviceId, fingerprint) pair", fileText([follow(DEV_1, 1), follow(DEV_1, 1, { activityToken: TOKEN_B })])],
    ["four follows for one device", fileText([1, 2, 3, 4].map((n) => follow(DEV_1, n)))],
    ["a total over maxTotal", fileText([follow(DEV_1, 1), follow(DEV_2, 2)]), 1],
    ["an oversize file", " ".repeat(FOLLOWS_FILE_MAX_BYTES + 1)],
  ];

  for (const [name, content, maxTotal] of cases) {
    test(`${name} → renamed follows.json.corrupt-<ms>, empty, quarantined`, async () => {
      const { fs, store } = await rig(content, maxTotal === undefined ? {} : { maxTotal });
      expect(store.loadStatus).toBe("quarantined");
      expect(store.list()).toEqual([]);
      expect(fs.files.has(PATH)).toBe(false);
      const aside = `${PATH}.corrupt-${START}`;
      expect(aside).toMatch(/\/follows\.json\.corrupt-\d+$/);
      expect(fs.files.has(aside)).toBe(true);
      expect(eventsNamed("push_follows_corrupt")).toEqual([
        { ts: expect.any(String), event: "push_follows_corrupt", ok: false, quarantined: true },
      ]);
      expect(writes(fs)).toBe(0);

      // The store stays usable; the first successful write creates a fresh file.
      expect((await store.upsert(follow(DEV_1, 1), FOLLOW_MAX_PER_DEVICE)).ok).toBe(true);
      expect(fs.text(PATH)).toBe(canonicalText([follow(DEV_1, 1)]));
    });
  }

  test("a read error other than ENOENT quarantines", async () => {
    const fs = memoryPushFs();
    fs.failNext("readFile", { code: "EACCES" });
    const { store } = await rig(fileText([]), { fs });
    expect(store.loadStatus).toBe("quarantined");
  });

  test("a failed rename logs quarantined:false with the code and still starts empty", async () => {
    const fs = memoryPushFs();
    fs.failNext("rename", { code: "EXDEV" });
    const { store } = await rig("{not json", { fs });
    expect(store.loadStatus).toBe("quarantined");
    expect(store.list()).toEqual([]);
    expect(fs.files.has(PATH)).toBe(true);
    expect(eventsNamed("push_follows_corrupt")).toEqual([
      { ts: expect.any(String), event: "push_follows_corrupt", ok: false, quarantined: false, code: "EXDEV" },
    ]);
    await store.upsert(follow(DEV_1, 1), FOLLOW_MAX_PER_DEVICE);
    expect(fs.text(PATH)).toBe(canonicalText([follow(DEV_1, 1)]));
  });

  test("a missing file loads ok and empty without renaming or writing", async () => {
    const { fs, store } = await rig();
    expect(store.loadStatus).toBe("ok");
    expect(fs.calls.some((c) => c.startsWith("rename "))).toBe(false);
    expect(events()).toEqual([]);
  });
});

describe("follow store: prune", () => {
  test("follows of devices not in the registry are pruned at load and written once", async () => {
    const { fs, store } = await rig(
      fileText([follow(DEV_1, 1), follow(DEV_GONE, 2), follow(DEV_2, 3), follow(DEV_GONE, 4)]),
    );
    expect(store.loadStatus).toBe("ok");
    expect(store.list()).toEqual([follow(DEV_1, 1), follow(DEV_2, 3)]);
    expect(store.forDevice(DEV_GONE)).toEqual([]);
    expect(writes(fs)).toBe(1);
    expect(fs.text(PATH)).toBe(canonicalText([follow(DEV_1, 1), follow(DEV_2, 3)]));
    expect(eventsNamed("push_follows_pruned")).toEqual([
      { ts: expect.any(String), event: "push_follows_pruned", ok: true, count: 2 },
    ]);
  });

  test("nothing to prune writes nothing", async () => {
    const { fs } = await rig(fileText([follow(DEV_1, 1)]));
    expect(writes(fs)).toBe(0);
    expect(eventsNamed("push_follows_pruned")).toEqual([]);
  });
});

describe("follow store: write failure", () => {
  test("a failed write leaves memory unchanged and sets sticky; the next success clears it", async () => {
    const { fs, store } = await rig(fileText([follow(DEV_1, 1)]));
    const before = store.list();
    fs.failNext("storeWrite", { code: "ENOSPC", step: "write" });
    expect(await store.upsert(follow(DEV_1, 2), FOLLOW_MAX_PER_DEVICE)).toEqual({ ok: false, kind: "write-failed" });
    expect(store.list()).toBe(before);
    expect(store.get({ deviceId: DEV_1, fingerprint: fp(2) })).toBeUndefined();
    expect(store.writeFailedSticky).toBe(true);
    expect(fs.text(PATH)).toBe(fileText([follow(DEV_1, 1)]));
    expect(eventsNamed("push_follows_write_failed")).toEqual([
      { ts: expect.any(String), event: "push_follows_write_failed", ok: false, step: "write", code: "ENOSPC" },
    ]);

    fs.failNext("storeWrite", { code: "EIO" });
    fs.failNext("storeWrite", { code: "EIO" });
    expect(await store.remove({ deviceId: DEV_1, fingerprint: fp(1) })).toBe("write-failed");
    expect(await store.removeDevice(DEV_1)).toBe("write-failed");
    expect(store.list()).toBe(before);
    expect(store.writeFailedSticky).toBe(true);

    expect((await store.upsert(follow(DEV_1, 2), FOLLOW_MAX_PER_DEVICE)).ok).toBe(true);
    expect(store.writeFailedSticky).toBe(false);
    expect(eventsNamed("push_follows_recovered")).toHaveLength(1);
  });

  test("no log line carries the activity token", async () => {
    const { fs, store } = await rig(fileText([follow(DEV_1, 1), follow(DEV_GONE, 2)]));
    fs.failNext("storeWrite", { code: "ENOSPC" });
    await store.upsert(follow(DEV_1, 3), FOLLOW_MAX_PER_DEVICE);
    await store.upsert(follow(DEV_1, 3), FOLLOW_MAX_PER_DEVICE);
    for (const call of logSpy.mock.calls) expect(String(call[0])).not.toContain(TOKEN_A);
  });
});

describe("follow store: removal", () => {
  test("removeDevice removes every follow of the device and fires onRemoved per key", async () => {
    const { fs, store } = await rig(
      fileText([follow(DEV_1, 1), follow(DEV_2, 2), follow(DEV_1, 3), follow(DEV_1, 4)]),
    );
    const seen: FollowKey[] = [];
    store.onRemoved((key) => seen.push(key));
    expect(await store.removeDevice(DEV_1)).toBe(3);
    expect(store.list()).toEqual([follow(DEV_2, 2)]);
    expect(store.forDevice(DEV_1)).toEqual([]);
    expect(seen).toEqual([
      { deviceId: DEV_1, fingerprint: fp(1) },
      { deviceId: DEV_1, fingerprint: fp(3) },
      { deviceId: DEV_1, fingerprint: fp(4) },
    ]);
    expect(writes(fs)).toBe(1);
    expect(fs.text(PATH)).toBe(canonicalText([follow(DEV_2, 2)]));
  });

  test("onRemoved fires only after a successful write; a throwing listener is caught and logged", async () => {
    const { fs, store } = await rig(fileText([follow(DEV_1, 1)]));
    const seen: FollowKey[] = [];
    store.onRemoved(() => {
      throw new Error("listener failure");
    });
    const unsubscribe = store.onRemoved((key) => seen.push(key));
    fs.failNext("storeWrite", { code: "EIO" });
    expect(await store.remove({ deviceId: DEV_1, fingerprint: fp(1) })).toBe("write-failed");
    expect(seen).toEqual([]);
    expect(await store.remove({ deviceId: DEV_1, fingerprint: fp(1) })).toBe("removed");
    expect(seen).toEqual([{ deviceId: DEV_1, fingerprint: fp(1) }]);
    expect(eventsNamed("push_internal_error")).toEqual([
      { ts: expect.any(String), event: "push_internal_error", ok: false, route: "follows.onRemoved" },
    ]);
    unsubscribe();
    unsubscribe();
    await store.upsert(follow(DEV_1, 2), FOLLOW_MAX_PER_DEVICE);
    await store.remove({ deviceId: DEV_1, fingerprint: fp(2) });
    expect(seen).toHaveLength(1);
  });
});

describe("follow store: token guards", () => {
  test("markSent records the state while the token matches", async () => {
    const { store } = await rig(fileText([follow(DEV_1, 1)]));
    const key = { deviceId: DEV_1, fingerprint: fp(1) };
    expect(await store.markSent(key, TOKEN_A, STATE, HASH, "2026-11-01T00:01:00.000Z")).toBe(true);
    expect(store.get(key)).toEqual(
      follow(DEV_1, 1, { lastState: STATE, lastSentHash: HASH, lastSentAt: "2026-11-01T00:01:00.000Z" }),
    );
  });

  test("markSent and remove(expectedToken) do nothing after the token was replaced", async () => {
    const { fs, store } = await rig(fileText([follow(DEV_1, 1)]));
    const key = { deviceId: DEV_1, fingerprint: fp(1) };
    await store.upsert(follow(DEV_1, 1, { activityToken: TOKEN_B }), FOLLOW_MAX_PER_DEVICE);
    const after = store.list();
    const written = writes(fs);
    const removed: FollowKey[] = [];
    store.onRemoved((k) => removed.push(k));

    expect(await store.markSent(key, TOKEN_A, STATE, HASH, "2026-11-01T00:01:00.000Z")).toBe(false);
    expect(await store.remove(key, { expectedToken: TOKEN_A })).toBe("not-found");
    expect(store.list()).toBe(after);
    expect(store.get(key)?.activityToken).toBe(TOKEN_B);
    expect(store.get(key)?.lastState).toBeNull();
    expect(writes(fs)).toBe(written);
    expect(removed).toEqual([]);

    expect(await store.remove(key, { expectedToken: TOKEN_B })).toBe("removed");
    expect(removed).toEqual([key]);
  });
});

// ---------------------------------------------------------------------------------------------------------------
// Cascade: every registry removal cause removes the device's follows (bindFollowCascade, as bootstrap wires it)
// ---------------------------------------------------------------------------------------------------------------

describe("follow store: device removal cascade", () => {
  const REG_PATH = "/data/push/devices.json";
  const APNS_1 = "a1".repeat(32);
  const APNS_2 = "b2".repeat(32);
  const SEEN = "2026-10-31T00:00:00.000Z";

  function deviceRecord(id: string, n: number, apnsToken: string, overrides: Partial<DeviceRecord> = {}): DeviceRecord {
    return {
      id,
      displayName: `Example iPhone ${n}`,
      credentialHash: n.toString(16).padStart(64, "0"),
      apnsToken,
      environment: "sandbox",
      preferences: { critical: true, warning: true, info: true },
      pairedAt: "2026-10-01T00:00:00.000Z",
      seenAt: SEEN,
      lastDelivery: null,
      ...overrides,
    };
  }

  interface CascadeRig {
    readonly clock: FakeClock;
    readonly registry: RegistryStore;
    readonly follows: FollowStore;
    readonly reasons: Array<[string, DeviceRemovalReason]>;
    readonly handlerDeps: PushHandlerDeps;
  }

  /** A registry with DEV_1 and DEV_2, two follows for DEV_1 and one for DEV_2, and the cascade bound. */
  async function cascadeRig(dev1: Partial<DeviceRecord> = {}): Promise<CascadeRig> {
    const fs = memoryPushFs();
    fs.seed(REG_PATH, JSON.stringify({ formatVersion: 1, devices: [deviceRecord(DEV_1, 1, APNS_1, dev1), deviceRecord(DEV_2, 2, APNS_2)] }));
    fs.seed(PATH, fileText([follow(DEV_1, 1), follow(DEV_2, 2), follow(DEV_1, 3)]));
    const clock = createFakeClock(START);
    const registry = await createDeviceStore(REG_PATH, {
      clock,
      timers: createFakeTimers(clock),
      readFile: fs.storeReadFile,
      writeFile: fs.storeWriteFile,
    });
    const follows = await createFollowStore(PATH, {
      clock,
      knownDeviceIds: new Set([DEV_1, DEV_2]),
      maxTotal: 300,
      readFile: fs.storeReadFile,
      writeFile: fs.storeWriteFile,
      rename: fs.rename,
    });
    const reasons: Array<[string, DeviceRemovalReason]> = [];
    registry.onRemoved((id, reason) => reasons.push([id, reason]));
    bindFollowCascade(registry, follows);
    const pairing = { gc: () => undefined } as unknown as PairingService;
    return { clock, registry, follows, reasons, handlerDeps: { pairing, store: registry, clock } };
  }

  async function until(predicate: () => boolean): Promise<void> {
    for (let i = 0; i < 200 && !predicate(); i++) await Bun.sleep(1);
    expect(predicate()).toBe(true);
  }

  /** DEV_1's follows are gone, DEV_2's remain, and the registry reported `reason` for `removed`. */
  async function expectCascaded(r: CascadeRig, removed: string, reason: DeviceRemovalReason): Promise<void> {
    const kept = removed === DEV_1 ? DEV_2 : DEV_1;
    await until(() => r.follows.forDevice(removed).length === 0);
    expect(r.reasons).toEqual([[removed, reason]]);
    expect(r.registry.get(removed)).toBeUndefined();
    expect(r.follows.list().every((f) => f.deviceId === kept)).toBe(true);
    expect(r.follows.forDevice(kept).length).toBeGreaterThan(0);
    expect(eventsNamed("push_internal_error")).toEqual([]);
  }

  test("revoked (DELETE /api/push/devices/:id)", async () => {
    const r = await cascadeRig();
    expect((await handleRevokeDevice(r.handlerDeps, DEV_1)).status).toBe(204);
    await expectCascaded(r, DEV_1, "revoked");
  });

  test("self (DELETE /api/push/device)", async () => {
    const r = await cascadeRig();
    expect((await handleRemoveSelf(r.handlerDeps, DEV_1)).status).toBe(204);
    await expectCascaded(r, DEV_1, "self");
  });

  test("expired (the sweep)", async () => {
    const r = await cascadeRig();
    r.clock.advance(PUSH_LIMITS.deviceExpiryMs);
    // DEV_2 was seen just now; only DEV_1 is past the cutoff.
    const refreshed = await r.registry.mutate((devices) => ({
      kind: "commit",
      devices: devices.map((d) => (d.id === DEV_2 ? { ...d, seenAt: new Date(r.clock.nowMs()).toISOString() } : d)),
      result: null,
    }));
    expect(refreshed.ok).toBe(true);
    r.clock.advance(1);
    const sweep = createSweep({ store: r.registry, pairing: r.handlerDeps.pairing, clock: r.clock, timers: createFakeTimers(r.clock) });
    try {
      await sweep.runOnce();
    } finally {
      sweep.close();
    }
    await expectCascaded(r, DEV_1, "expired");
  });

  test("dead-token (a 410 through the delivery queue)", async () => {
    const r = await cascadeRig();
    const gone: ApnsResult = { kind: "response", status: 410, reason: "Unregistered" };
    const apns: ApnsClient = { send: () => Promise.resolve(gone), close: () => Promise.resolve() };
    const memory = createNotifiedMemory();
    const queues = createDeviceQueues({
      apns,
      store: r.registry,
      memory,
      monitor: createDeliveryMonitor({ clock: r.clock }),
      clock: r.clock,
      timers: createFakeTimers(r.clock),
      random: { bytes: (n) => new Uint8Array(n), unit: () => 0 },
      topic: "com.example.pulse",
    });
    try {
      const dev = r.registry.get(DEV_1);
      if (dev === undefined) throw new Error("no device");
      const plan = planDeliveries(amNotification({ alerts: [amAlert({ fingerprint: fp(1) })] }), [dev], memory, {
        badge: null,
        nowMs: r.clock.nowMs(),
      });
      queues.enqueue(plan.perDevice.get(DEV_1) ?? []);
      await until(() => r.registry.get(DEV_1) === undefined);
      await queues.idle();
    } finally {
      queues.close();
    }
    await expectCascaded(r, DEV_1, "dead-token");
  });

  test("superseded (another device registers the same APNs token)", async () => {
    const r = await cascadeRig();
    const res = await handleRegisterDevice(r.handlerDeps, DEV_2, {
      apnsToken: APNS_1,
      environment: "sandbox",
      preferences: { critical: true, warning: true, info: true },
    });
    expect(res.status).toBe(200);
    await expectCascaded(r, DEV_1, "superseded");
  });
});
