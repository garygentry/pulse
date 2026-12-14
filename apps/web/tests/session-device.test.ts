// apps/web/tests/session-device.test.ts — the per-request `device` block of GET /api/session.
//
// Covers: no X-Pulse-Device → no `device` member and unchanged body bytes; one case per denial row (mode none,
// push inactive, unrecognised credential, no trusted identity, both writes → null, store degraded, other
// capability denial); the invariant `denial === null` ⇔ both writes; an invalid credential still answers 200; a
// throwing provider yields the fail-closed block. Dispatch runs in process; no port is bound.

import { afterEach, describe, expect, test } from "bun:test";

import { CONTRACT_VERSION, currentServerCapabilities } from "@pulse/web-data/contract";
import type { SessionDevice } from "@pulse/web-data/wire";

import type { StaticAssets } from "../src/server/assets.js";
import { loadServerConfig } from "../src/server/config.js";
import { resetWritePathProvider, setWritePathProvider } from "../src/server/mutations/session-provider.js";
import { WRITE_PATH_STORES, type WritePathSnapshot, type WritePathStore } from "../src/server/mutations/write-path.js";
import {
  currentSessionDevice,
  resetSessionDeviceProvider,
  sessionDeviceFrom,
  setSessionDeviceProvider,
} from "../src/server/push/device-provider.js";
import type { DeviceRecord } from "../src/server/push/registry/schema.js";
import { hashCredential } from "../src/server/push/secrets.js";
import { createServerRuntime } from "../src/server/refresh.js";
import { dispatch, type RequestServices } from "../src/server/router.js";

const CREDENTIAL = "A".repeat(43);
const UNKNOWN_CREDENTIAL = "B".repeat(43);
const DEVICE_ID = "dev_AAAAAAAAAAA";
const TRUSTED_PEER = "10.0.0.42";

function env(over: Record<string, string | undefined> = {}): Record<string, string | undefined> {
  return {
    PULSE_VM_URL: "http://victoriametrics:8428",
    PULSE_ALERTMANAGER_URL: "http://alertmanager:9093",
    PULSE_GATUS_URL: "http://gatus:8080",
    PULSE_VMALERT_URL: "http://vmalert:8880",
    ...over,
  };
}

const PROXY = env({ PULSE_WEB_AUTH_MODE: "proxy-header", PULSE_WEB_TRUSTED_PROXIES: "10.0.0.0/24" });
const NONE = env();

const stubAssets: StaticAssets = { get: () => undefined, shell: () => "<!doctype html><div id=app></div>" };

function services(peerIp: string | null): RequestServices {
  return { peerIp, disableTimeout() {} };
}

function record(credential: string): DeviceRecord {
  return {
    id: DEVICE_ID,
    displayName: "Example iPhone",
    credentialHash: hashCredential(credential),
    apnsToken: null,
    environment: null,
    preferences: { critical: true, warning: true, info: true },
    pairedAt: "2026-01-01T00:00:00.000Z",
    seenAt: "2026-01-01T00:00:00.000Z",
    lastDelivery: null,
  };
}

const known = record(CREDENTIAL);
const index = { byCredentialHash: (hash: string) => (hash === known.credentialHash ? known : undefined) };

function installIndex(): void {
  setSessionDeviceProvider({ deviceIndex: () => index });
}

function snapshot(failing: Partial<Record<WritePathStore, true>> = {}): WritePathSnapshot {
  const out = {} as Record<WritePathStore, { ok: boolean; reason: "write-failed" | null }>;
  for (const s of WRITE_PATH_STORES) out[s] = failing[s] ? { ok: false, reason: "write-failed" } : { ok: true, reason: null };
  return out;
}

interface Answer {
  readonly status: number;
  readonly text: string;
  readonly body: Record<string, unknown> & { device?: SessionDevice };
}

async function session(cfgEnv: Record<string, string | undefined>, headers: Record<string, string>): Promise<Answer> {
  const runtime = createServerRuntime(loadServerConfig(cfgEnv));
  const req = new Request("http://web:8080/api/session", { method: "GET", headers });
  const res = await dispatch(req, "/api/session", runtime, stubAssets, services(TRUSTED_PEER));
  const text = await res.text();
  return { status: res.status, text, body: JSON.parse(text) as Answer["body"] };
}

/** Every device block observed in this file, for the invariant check. */
const observed: SessionDevice[] = [];

function expectBlock(actual: SessionDevice | undefined, expected: SessionDevice): void {
  expect(actual).toEqual(expected);
  observed.push(actual!);
}

afterEach(() => {
  resetSessionDeviceProvider();
  resetWritePathProvider();
});

describe("GET /api/session device block", () => {
  test("no X-Pulse-Device → no device member and the pre-change body bytes", async () => {
    installIndex();
    setWritePathProvider(() => snapshot());
    const a = await session(PROXY, { "Remote-User": "alice" });
    expect(a.status).toBe(200);
    expect("device" in a.body).toBe(false);
    // The body as built before the device block existed, member by member.
    const preChange = {
      identity: a.body.identity,
      authMode: "proxy-header",
      capabilities: { silence: true, ack: true, proposeEstateEdit: true },
      contract: {
        major: CONTRACT_VERSION.major,
        minor: CONTRACT_VERSION.minor,
        capabilities: currentServerCapabilities(),
      },
    };
    expect(a.text).toBe(JSON.stringify(preChange));
    expect(currentSessionDevice(new Headers(), null, "proxy-header")).toBeUndefined();
  });

  test("the device block is appended last", async () => {
    installIndex();
    setWritePathProvider(() => snapshot());
    const a = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expect(Object.keys(a.body).at(-1)).toBe("device");
  });

  test("row 1: mode none → auth-mode-none, both writes false, credential still recognised", async () => {
    installIndex();
    const a = await session(NONE, { "X-Pulse-Device": CREDENTIAL });
    expect(a.status).toBe(200);
    expectBlock(a.body.device, {
      recognised: true,
      id: DEVICE_ID,
      writes: { ack: false, silence: false },
      denial: "auth-mode-none",
    });
  });

  test("row 2: no provider → push-inactive", async () => {
    setWritePathProvider(() => snapshot());
    const a = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expectBlock(a.body.device, {
      recognised: false,
      id: null,
      writes: { ack: false, silence: false },
      denial: "push-inactive",
    });
  });

  test("row 2: provider reporting no index (push inactive) → push-inactive", async () => {
    setSessionDeviceProvider({ deviceIndex: () => null });
    setWritePathProvider(() => snapshot());
    const a = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expectBlock(a.body.device, {
      recognised: false,
      id: null,
      writes: { ack: false, silence: false },
      denial: "push-inactive",
    });
  });

  test("row 3: unknown or invalid credential → device-unrecognised, still 200", async () => {
    installIndex();
    setWritePathProvider(() => snapshot());
    for (const value of [UNKNOWN_CREDENTIAL, "not-a-credential", "", `${CREDENTIAL}, ${CREDENTIAL}`]) {
      const a = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": value });
      expect(a.status).toBe(200);
      expectBlock(a.body.device, {
        recognised: false,
        id: null,
        writes: { ack: false, silence: false },
        denial: "device-unrecognised",
      });
    }
  });

  test("row 4: no trusted identity → no-trusted-identity", async () => {
    installIndex();
    setWritePathProvider(() => snapshot());
    const a = await session(PROXY, { "X-Pulse-Device": CREDENTIAL });
    expectBlock(a.body.device, {
      recognised: true,
      id: DEVICE_ID,
      writes: { ack: false, silence: false },
      denial: "no-trusted-identity",
    });
  });

  test("row 5: both writes available → denial null", async () => {
    installIndex();
    setWritePathProvider(() => snapshot());
    const a = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expectBlock(a.body.device, {
      recognised: true,
      id: DEVICE_ID,
      writes: { ack: true, silence: true },
      denial: null,
    });
  });

  test("row 6: a degraded store → write-path-degraded (one write may stay available)", async () => {
    installIndex();
    setWritePathProvider(() => snapshot({ alertmanager: true }));
    const a = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expectBlock(a.body.device, {
      recognised: true,
      id: DEVICE_ID,
      writes: { ack: true, silence: false },
      denial: "write-path-degraded",
    });

    // No write path installed at all reads as a store denial too (audit not-configured).
    resetWritePathProvider();
    const b = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expectBlock(b.body.device, {
      recognised: true,
      id: DEVICE_ID,
      writes: { ack: false, silence: false },
      denial: "write-path-degraded",
    });
  });

  test("row 7: a non-store capability denial → capability-false", () => {
    // With a trusted identity in proxy-header mode the capability rule only ever denies by store, so this row is
    // driven through the pure table with a non-store denial.
    const block = sessionDeviceFrom({
      authMode: "proxy-header",
      indexPresent: true,
      deviceId: DEVICE_ID,
      identity: { subject: "alice", displayName: "alice" } as never,
      capabilities: {
        flags: { ack: false, silence: true },
        denials: { ack: { kind: "identity" }, silence: null },
      },
    });
    expectBlock(block, {
      recognised: true,
      id: DEVICE_ID,
      writes: { ack: false, silence: true },
      denial: "capability-false",
    });
    expect(Object.isFrozen(block)).toBe(true);
    expect(Object.isFrozen(block.writes)).toBe(true);
  });

  test("a throwing provider yields the fail-closed block, still 200", async () => {
    const failClosed: SessionDevice = {
      recognised: false,
      id: null,
      writes: { ack: false, silence: false },
      denial: "device-unrecognised",
    };
    setSessionDeviceProvider({
      deviceIndex: () => {
        throw new Error("boom");
      },
    });
    setWritePathProvider(() => snapshot());
    const a = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expect(a.status).toBe(200);
    expectBlock(a.body.device, failClosed);

    // Same in mode none: the failure wins over every other row.
    const b = await session(NONE, { "X-Pulse-Device": CREDENTIAL });
    expect(b.status).toBe(200);
    expectBlock(b.body.device, failClosed);

    // Headers whose read throws: the whole computation fails closed, frozen.
    installIndex();
    const exploding = {
      has: () => {
        throw new Error("boom");
      },
    } as unknown as Headers;
    const c = currentSessionDevice(exploding, null, "proxy-header");
    expectBlock(c, failClosed);
    expect(Object.isFrozen(c)).toBe(true);
    expect(Object.isFrozen(c!.writes)).toBe(true);

    // A throwing write-path provider is already fail-closed upstream (a store denial), never a 500.
    setWritePathProvider(() => {
      throw new Error("boom");
    });
    const d = await session(PROXY, { "Remote-User": "alice", "X-Pulse-Device": CREDENTIAL });
    expect(d.status).toBe(200);
    expectBlock(d.body.device, {
      recognised: true,
      id: DEVICE_ID,
      writes: { ack: false, silence: false },
      denial: "write-path-degraded",
    });
  });

  test("over every case, denial === null ⇔ both writes are true", () => {
    expect(observed.length).toBeGreaterThan(10);
    for (const block of observed) {
      expect(block.denial === null).toBe(block.writes.ack && block.writes.silence);
    }
  });
});
