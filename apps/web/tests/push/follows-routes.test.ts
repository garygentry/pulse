// Follow routes through the push dispatcher: PUT and DELETE /api/push/device/follows/:fingerprint. Covers the 200
// result, every refusal (400/401/404/409/413/503), the 405 Allow list, the idempotent 204 and a replacing re-PUT.

import { afterEach, beforeEach, describe, expect, spyOn, test, type Mock } from "bun:test";

import type { CycleState } from "@pulse/web-data/cycle";
import type { IdentityConfig } from "@pulse/web-data/identity";

import type { ConfiguredPushServices, MisconfiguredPushServices, PushServices } from "../../src/server/push/bootstrap.js";
import { PUSH_LIMITS } from "../../src/server/push/constants.js";
import { FOLLOW_START_SKEW_MS } from "../../src/server/push/follows/constants.js";
import { createFollowStore, type FollowStore } from "../../src/server/push/follows/store.js";
import type { DeviceRecord } from "../../src/server/push/registry/schema.js";
import { createDeviceStore, type RegistryStore } from "../../src/server/push/registry/store.js";
import { createPushDispatcher } from "../../src/server/push/routes.js";
import { hashCredential } from "../../src/server/push/secrets.js";
import type { ServerRuntime } from "../../src/server/refresh.js";
import type { ServerContext } from "../../src/shared/registry.js";
import { createFakeClock, createFakeTimers, memoryPushFs, type FakeClock, type MemoryPushFs } from "./helpers/fakes.js";

const START = Date.parse("2026-01-01T00:00:00.000Z");
const HOUR = 3_600_000;
const CREDENTIAL = "A".repeat(43);
const OTHER_CREDENTIAL = "B".repeat(43);
const DEVICE_ID = "dev_AAAAAAAAAAA";
const BARE_DEVICE_ID = "dev_BBBBBBBBBBB";
const TOKEN = "0".repeat(64);
const FP = "0123456789abcdef";
const FP_2 = "0000000000000002";
const FP_3 = "0000000000000003";
const FP_4 = "0000000000000004";
const ABSENT_FP = "00000000000000ff";
const ORIGIN = "http://localhost";
const DEVICES_PATH = "/data/push/devices.json";
const FOLLOWS_PATH = "/data/push/follows.json";
const NONE_IDENTITY: IdentityConfig = { mode: "none", headerName: "Remote-User", trustedProxies: [] };

function device(overrides: Partial<DeviceRecord> = {}): DeviceRecord {
  return {
    id: DEVICE_ID,
    displayName: "Example iPhone",
    credentialHash: hashCredential(CREDENTIAL),
    apnsToken: "0".repeat(64),
    environment: "sandbox",
    preferences: { critical: true, warning: true, info: true },
    pairedAt: "2025-12-31T00:00:00.000Z",
    seenAt: "2025-12-31T00:00:00.000Z",
    lastDelivery: null,
    ...overrides,
  };
}

/** A cycle stub whose alert list holds exactly these fingerprints (the follow handler reads nothing else). */
function cycleWith(...fingerprints: string[]): CycleState {
  return { alerts: { value: { alerts: fingerprints.map((fingerprint) => ({ fingerprint })) } } } as unknown as CycleState;
}

function runtimeWith(cycle: CycleState | null): ServerRuntime {
  const ctx = Object.freeze({ estate: null, cycle, identity: null, snapshot: null }) as unknown as ServerContext;
  return { getContext: () => ctx } as unknown as ServerRuntime;
}

interface Rig {
  readonly services: ConfiguredPushServices;
  readonly fs: MemoryPushFs;
  readonly clock: FakeClock;
  readonly registry: RegistryStore;
  readonly follows: FollowStore;
  /** Replace the runtime the follow handlers read the latest cycle from; null = not attached. */
  attach(runtime: ServerRuntime | null): void;
}

async function rig(opts: { cycle?: CycleState | null } = {}): Promise<Rig> {
  const fs = memoryPushFs();
  fs.seed(
    DEVICES_PATH,
    JSON.stringify({
      formatVersion: 1,
      devices: [
        device(),
        device({ id: BARE_DEVICE_ID, credentialHash: hashCredential(OTHER_CREDENTIAL), apnsToken: null, environment: null }),
      ],
    }),
  );
  const clock = createFakeClock(START + HOUR);
  const timers = createFakeTimers(clock);
  const registry = await createDeviceStore(DEVICES_PATH, {
    clock,
    timers,
    readFile: fs.storeReadFile,
    writeFile: fs.storeWriteFile,
  });
  const follows = await createFollowStore(FOLLOWS_PATH, {
    clock,
    knownDeviceIds: new Set(registry.list().map((d) => d.id)),
    maxTotal: 300,
    readFile: fs.storeReadFile,
    writeFile: fs.storeWriteFile,
    rename: fs.rename,
  });
  let runtime: ServerRuntime | null = opts.cycle === null ? null : runtimeWith(opts.cycle ?? cycleWith(FP, FP_2, FP_3, FP_4));
  const services: ConfiguredPushServices = Object.freeze({
    state: "configured",
    identity: NONE_IDENTITY,
    externalUrl: { state: "unset" } as ConfiguredPushServices["externalUrl"],
    maxDevices: 20,
    webhook: "off",
    admin: "off",
    webhookSecret: null,
    operatorSecret: null,
    topic: "com.example.pulse",
    store: registry,
    follows,
    pairing: {} as never,
    memory: {} as never,
    queues: {} as never,
    apns: {} as never,
    signer: {} as never,
    monitor: {} as never,
    intake: {} as never,
    getRuntime: () => runtime,
    clock,
    random: {} as never,
    timers,
  });
  return {
    services,
    fs,
    clock,
    registry,
    follows,
    attach: (next) => {
      runtime = next;
    },
  };
}

interface CallInit {
  readonly method?: string;
  readonly headers?: Record<string, string>;
  readonly body?: string;
}

async function call(services: PushServices, pathname: string, init: CallInit = {}): Promise<Response> {
  const request = new Request(`${ORIGIN}${pathname}`, {
    method: init.method ?? "GET",
    ...(init.headers !== undefined ? { headers: init.headers } : {}),
    ...(init.body !== undefined ? { body: init.body } : {}),
  });
  const res = await createPushDispatcher(services)({ request, pathname, peerIp: "127.0.0.1" });
  if (res === null) throw new Error("the push dispatcher did not answer");
  return res;
}

const AUTH = { authorization: `Bearer ${CREDENTIAL}` };
const JSON_TYPE = { "content-type": "application/json" };

function followBody(overrides: Record<string, unknown> = {}): string {
  return JSON.stringify({ activityToken: TOKEN, startedAt: new Date(START).toISOString(), ...overrides });
}

function put(services: PushServices, fingerprint: string, body: string = followBody(), headers: Record<string, string> = { ...AUTH, ...JSON_TYPE }): Promise<Response> {
  return call(services, `/api/push/device/follows/${fingerprint}`, { method: "PUT", headers, body });
}

function del(services: PushServices, fingerprint: string, headers: Record<string, string> = AUTH): Promise<Response> {
  return call(services, `/api/push/device/follows/${fingerprint}`, { method: "DELETE", headers });
}

interface ErrorBody {
  readonly code: string;
  readonly message: string;
  readonly details?: { readonly reason?: string; readonly fields?: string };
}

async function errorOf(res: Response): Promise<ErrorBody> {
  return (await res.json()) as ErrorBody;
}

let logSpy: Mock<(...args: unknown[]) => void>;
let lines: string[];

function events(name: string): Array<Record<string, unknown>> {
  return lines.map((l) => JSON.parse(l) as Record<string, unknown>).filter((e) => e["event"] === name);
}

beforeEach(() => {
  lines = [];
  logSpy = spyOn(console, "log").mockImplementation((...args: unknown[]) => {
    lines.push(String(args[0]));
  });
});

afterEach(() => {
  logSpy.mockRestore();
  // The activity token and the credential never reach a log line.
  for (const line of lines) {
    expect(line.includes(TOKEN)).toBe(false);
    expect(line.includes(CREDENTIAL)).toBe(false);
  }
});

describe("PUT /api/push/device/follows/:fingerprint", () => {
  test("200 with endsAt = startedAt + 8 h, persisted and logged without the token", async () => {
    const r = await rig();
    const res = await put(r.services, FP, followBody({ activityToken: "AB".repeat(32) }));
    expect(res.status).toBe(200);
    expect(res.headers.get("cache-control")).toBe("private, no-store");
    expect(await res.json()).toEqual({ fingerprint: FP, endsAt: "2026-01-01T08:00:00.000Z" });
    const stored = r.follows.get({ deviceId: DEVICE_ID, fingerprint: FP });
    expect(stored).toEqual({
      deviceId: DEVICE_ID,
      fingerprint: FP,
      activityToken: "ab".repeat(32),
      environment: "sandbox",
      startedAt: "2026-01-01T00:00:00.000Z",
      endsAt: "2026-01-01T08:00:00.000Z",
      lastSentHash: null,
      lastSentAt: null,
      lastState: null,
    });
    expect(events("push_follow_set")).toEqual([
      expect.objectContaining({ ok: true, deviceId: DEVICE_ID, fingerprint: FP, kind: "created" }),
    ]);
    expect(lines.some((l) => l.includes("ab".repeat(32)))).toBe(false);
  });

  test("a re-PUT replaces the follow: new token and window, one follow, kind replaced", async () => {
    const r = await rig();
    expect((await put(r.services, FP)).status).toBe(200);
    const later = new Date(START + HOUR / 2).toISOString();
    const res = await put(r.services, FP, followBody({ activityToken: "1".repeat(64), startedAt: later }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ fingerprint: FP, endsAt: "2026-01-01T08:30:00.000Z" });
    expect(r.follows.forDevice(DEVICE_ID)).toHaveLength(1);
    expect(r.follows.get({ deviceId: DEVICE_ID, fingerprint: FP })?.activityToken).toBe("1".repeat(64));
    expect(events("push_follow_set").map((e) => e["kind"])).toEqual(["created", "replaced"]);
  });

  test("400 for a bad token, with fields activityToken", async () => {
    const r = await rig();
    for (const activityToken of ["0".repeat(63), "zz".repeat(32), "0".repeat(201)]) {
      const res = await put(r.services, FP, followBody({ activityToken }));
      expect(res.status).toBe(400);
      const body = await errorOf(res);
      expect(body.code).toBe("INVALID_REQUEST");
      expect(body.details?.fields).toContain("activityToken");
    }
    expect(r.follows.list()).toEqual([]);
  });

  test("400 for a startedAt too far in the future or already expired, with fields startedAt", async () => {
    const r = await rig();
    const now = START + HOUR;
    const cases = [
      new Date(now + FOLLOW_START_SKEW_MS + 1).toISOString(), // future beyond the skew
      new Date(now - 8 * HOUR).toISOString(), // ends exactly now
      new Date(now - 9 * HOUR).toISOString(), // long over
    ];
    for (const startedAt of cases) {
      const res = await put(r.services, FP, followBody({ startedAt }));
      expect(res.status).toBe(400);
      expect(await errorOf(res)).toEqual(expect.objectContaining({ code: "INVALID_REQUEST", details: { fields: "startedAt" } }));
    }
    // Inside the skew is accepted.
    expect((await put(r.services, FP, followBody({ startedAt: new Date(now + FOLLOW_START_SKEW_MS).toISOString() }))).status).toBe(200);
    expect(r.follows.list()).toHaveLength(1);
  });

  test("400 for an unknown member, a non-UTC startedAt and the wrong content type", async () => {
    const r = await rig();
    expect((await put(r.services, FP, JSON.stringify({ activityToken: TOKEN, startedAt: new Date(START).toISOString(), extra: 1 }))).status).toBe(400);
    expect((await put(r.services, FP, followBody({ startedAt: "2026-01-01T01:00:00.000+01:00" }))).status).toBe(400);
    expect((await put(r.services, FP, followBody(), { ...AUTH, "content-type": "text/plain" })).status).toBe(400);
    expect((await put(r.services, FP, "not json")).status).toBe(400);
    expect(r.follows.list()).toEqual([]);
  });

  test("400 for a device that has no APNs environment yet, with fields environment", async () => {
    const r = await rig();
    const res = await put(r.services, FP, followBody(), { authorization: `Bearer ${OTHER_CREDENTIAL}`, ...JSON_TYPE });
    expect(res.status).toBe(400);
    expect(await errorOf(res)).toEqual(expect.objectContaining({ code: "INVALID_REQUEST", details: { fields: "environment" } }));
  });

  test("413 for a body over 4096 bytes", async () => {
    const r = await rig();
    const res = await put(r.services, FP, followBody({ activityToken: "0".repeat(4100) }));
    expect(res.status).toBe(413);
    expect((await errorOf(res)).code).toBe("PAYLOAD_TOO_LARGE");
  });

  test("401 with a body identical to PUT /api/push/device's 401, checked before the body", async () => {
    const r = await rig();
    for (const headers of [{}, { authorization: `Bearer ${"C".repeat(43)}` }, { authorization: "Basic x" }]) {
      const follow = await put(r.services, FP, "not json", { ...headers, ...JSON_TYPE });
      const register = await call(r.services, "/api/push/device", { method: "PUT", headers: { ...headers, ...JSON_TYPE }, body: "{}" });
      expect(follow.status).toBe(401);
      expect(register.status).toBe(401);
      expect(await follow.text()).toBe(await register.text());
      const unfollow = await del(r.services, FP, headers);
      expect(unfollow.status).toBe(401);
    }
  });

  test("404 alert-not-found with details.reason for a fingerprint absent from the latest cycle", async () => {
    const r = await rig();
    const res = await put(r.services, ABSENT_FP);
    expect(res.status).toBe(404);
    expect(await errorOf(res)).toEqual(expect.objectContaining({ code: "API_NOT_FOUND", details: { reason: "alert-not-found" } }));
    expect(r.follows.list()).toEqual([]);
  });

  test("404 without a reason for a malformed fingerprint, on both methods", async () => {
    const r = await rig();
    for (const bad of ["0123456789ABCDEF", "0123", "dev_AAAAAAAAAAA"]) {
      for (const res of [await put(r.services, bad), await del(r.services, bad)]) {
        expect(res.status).toBe(404);
        const body = await errorOf(res);
        expect(body.code).toBe("API_NOT_FOUND");
        expect(body.details).toBeUndefined();
      }
    }
  });

  test("409 follow-limit for a fourth fingerprint; replacing one of the three still succeeds", async () => {
    const r = await rig();
    for (const fp of [FP, FP_2, FP_3]) expect((await put(r.services, fp)).status).toBe(200);
    const res = await put(r.services, FP_4);
    expect(res.status).toBe(409);
    expect(await errorOf(res)).toEqual(expect.objectContaining({ code: "INVALID_REQUEST", details: { reason: "follow-limit" } }));
    expect(r.follows.forDevice(DEVICE_ID)).toHaveLength(3);
    expect((await put(r.services, FP_2)).status).toBe(200);
  });

  test("503 before the first cycle and before the runtime is attached", async () => {
    const detached = await rig({ cycle: null });
    expect((await put(detached.services, FP)).status).toBe(503);
    detached.attach(runtimeWith(null));
    const res = await put(detached.services, FP);
    expect(res.status).toBe(503);
    expect((await errorOf(res)).code).toBe("PUSH_UNAVAILABLE");
    detached.attach(runtimeWith(cycleWith(FP)));
    expect((await put(detached.services, FP)).status).toBe(200);
  });

  test("503 when the follow write fails; nothing is stored", async () => {
    const r = await rig();
    r.fs.failNext("storeWrite", { code: "EIO" });
    const res = await put(r.services, FP);
    expect(res.status).toBe(503);
    expect((await errorOf(res)).code).toBe("PUSH_UNAVAILABLE");
    expect(r.follows.list()).toEqual([]);
  });
});

describe("DELETE /api/push/device/follows/:fingerprint", () => {
  test("204 with an empty body whether or not a follow existed; logged only when removed", async () => {
    const r = await rig();
    expect((await put(r.services, FP)).status).toBe(200);
    for (let i = 0; i < 2; i++) {
      const res = await del(r.services, FP);
      expect(res.status).toBe(204);
      expect(await res.text()).toBe("");
      expect(res.headers.get("cache-control")).toBe("private, no-store");
    }
    expect(r.follows.list()).toEqual([]);
    expect(events("push_follow_removed")).toEqual([
      expect.objectContaining({ ok: true, deviceId: DEVICE_ID, fingerprint: FP, reason: "unfollow" }),
    ]);
    // A fingerprint that is not in the cycle can still be unfollowed.
    expect((await del(r.services, ABSENT_FP)).status).toBe(204);
  });

  test("503 when the removal write fails", async () => {
    const r = await rig();
    expect((await put(r.services, FP)).status).toBe(200);
    r.fs.failNext("storeWrite", { code: "EIO" });
    const res = await del(r.services, FP);
    expect(res.status).toBe(503);
    expect(r.follows.list()).toHaveLength(1);
  });
});

describe("routing", () => {
  test("405 with Allow: DELETE, PUT for any other method", async () => {
    const r = await rig();
    for (const method of ["GET", "POST", "PATCH", "HEAD", "OPTIONS"]) {
      const res = await call(r.services, `/api/push/device/follows/${FP}`, { method, headers: AUTH });
      expect(res.status).toBe(405);
      expect(res.headers.get("allow")).toBe("DELETE, PUT");
    }
  });

  test("503 on both methods when push is misconfigured", async () => {
    const misconfigured: MisconfiguredPushServices = {
      state: "misconfigured",
      identity: NONE_IDENTITY,
      maxDevices: PUSH_LIMITS.defaultMaxDevices,
    };
    for (const res of [await put(misconfigured, FP), await del(misconfigured, FP)]) {
      expect(res.status).toBe(503);
      expect((await errorOf(res)).code).toBe("PUSH_UNAVAILABLE");
    }
  });
});
