// Phone mutation client classification: the X-Pulse-Device header decides browser vs device, the credential is
// checked against the device index, and Sec-Fetch-Site gates device requests. Every failure is the same frozen value.
import { afterEach, beforeEach, describe, expect, setSystemTime, spyOn, test, type Mock } from "bun:test";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { CycleState } from "@pulse/web-data/cycle";
import type { FetchLike } from "@pulse/web-data/sources";
import {
  type AppliedMutation,
  authoriseMutationClient,
  DEVICE_HEADER,
  DEVICE_MUTATION_ACTIONS,
  hasDeviceHeader,
  isDeviceMutationAction,
} from "../src/server/mutations/client-auth.js";
import * as auditEncoding from "../src/server/mutations/audit.js";
import * as capabilityRule from "../src/server/mutations/capabilities.js";
import { MUTATION_BODY_MAX_BYTES } from "../src/server/mutations/constants.js";
import { appliedMutationFor } from "../src/server/mutations/dispatcher.js";
import { REFUSAL_POLICY, type RefusalReason } from "../src/server/mutations/refusal.js";
import type { MutationAction } from "../src/server/mutations/registry.js";
import type { DeviceCredentialIndex } from "../src/server/push/auth.js";
import { createDeviceStore, type RegistryStore } from "../src/server/push/registry/store.js";
import type { DeviceRecord } from "../src/server/push/registry/schema.js";
import { hashCredential } from "../src/server/push/secrets.js";
import { getRuntimeStatus } from "../src/server/refresh.js";
import { createFetchHandler, type MutationDispatchContext } from "../src/server/router.js";
import { __resetMetricsForTest, renderMetrics } from "../src/server/routes/metrics.js";
import { makeAlertsPayload } from "./alerts-fixtures.js";
import {
  fakeAlertmanagerFetch,
  type FakeAlertmanagerFetch,
  TEST_HOST,
  TRUSTED_PEER_IP,
  trustedRequest,
  UNTRUSTED_PEER_IP,
  writeRuntimeFor,
  type TrustedRequestOptions,
  type WriteRuntimeHarness,
} from "./mutations-fixtures.js";
import { createFakeClock, createFakeTimers } from "./push/helpers/fakes.js";

const CREDENTIAL = "A".repeat(21) + "b_-" + "9".repeat(19); // 43 chars
const REVOKED_CREDENTIAL = "Z".repeat(43);

function record(credential: string, id = "dev_AAAAAAAAAAA"): DeviceRecord {
  return {
    id,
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

function indexOf(records: readonly DeviceRecord[]): { byCredentialHash(hash: string): DeviceRecord | undefined } {
  const map = new Map(records.map((r) => [r.credentialHash, r]));
  return { byCredentialHash: (hash) => map.get(hash) };
}

const known = record(CREDENTIAL);
const index = indexOf([known]);

function headers(init: Record<string, string>): Headers {
  return new Headers(init);
}

describe("authoriseMutationClient", () => {
  test("no X-Pulse-Device header is a browser, even with Authorization: Bearer", () => {
    for (const h of [new Headers(), headers({ authorization: `Bearer ${CREDENTIAL}` })]) {
      const result = authoriseMutationClient(h, index);
      expect(result).toEqual({ ok: true, client: { kind: "browser" } });
      expect(Object.isFrozen(result)).toBe(true);
    }
  });

  test("no header is a browser even when push is inactive (null index)", () => {
    expect(authoriseMutationClient(new Headers(), null)).toEqual({ ok: true, client: { kind: "browser" } });
  });

  test("a header with a null index is device-unauthorized", () => {
    expect(authoriseMutationClient(headers({ [DEVICE_HEADER]: CREDENTIAL }), null)).toEqual({
      ok: false,
      refusal: "device-unauthorized",
    });
  });

  const REFUSED: ReadonlyArray<[string, Headers]> = [
    ["empty", headers({ [DEVICE_HEADER]: "" })],
    ["malformed", headers({ [DEVICE_HEADER]: "not-a-credential" })],
    ["unknown", headers({ [DEVICE_HEADER]: "Q".repeat(43) })],
    ["revoked", headers({ [DEVICE_HEADER]: REVOKED_CREDENTIAL })],
    ["comma-joined", headers({ [DEVICE_HEADER]: `${CREDENTIAL}, ${CREDENTIAL}` })],
    ["repeated", new Headers([[DEVICE_HEADER, CREDENTIAL], [DEVICE_HEADER, CREDENTIAL]])],
  ];

  test.each(REFUSED)("%s credential is device-unauthorized", (_name, h) => {
    const result = authoriseMutationClient(h, index);
    expect(result).toEqual({ ok: false, refusal: "device-unauthorized" });
    expect(Object.isFrozen(result)).toBe(true);
    expect(result).toBe(authoriseMutationClient(headers({ [DEVICE_HEADER]: "" }), index));
  });

  test.each(["cross-site", "none", "same-site"])("valid credential with Sec-Fetch-Site %s is cross-origin", (site) => {
    const result = authoriseMutationClient(headers({ [DEVICE_HEADER]: CREDENTIAL, "sec-fetch-site": site }), index);
    expect(result).toEqual({ ok: false, refusal: "cross-origin" });
    expect(Object.isFrozen(result)).toBe(true);
  });

  test("an invalid credential is device-unauthorized before Sec-Fetch-Site is considered", () => {
    expect(
      authoriseMutationClient(headers({ [DEVICE_HEADER]: REVOKED_CREDENTIAL, "sec-fetch-site": "cross-site" }), index),
    ).toEqual({ ok: false, refusal: "device-unauthorized" });
  });

  test.each([["same-origin"], [null]])("valid credential with Sec-Fetch-Site %p is the device", (site) => {
    const init: Record<string, string> = { [DEVICE_HEADER]: CREDENTIAL };
    if (site !== null) init["sec-fetch-site"] = site;
    const result = authoriseMutationClient(headers(init), index);
    expect(result).toEqual({ ok: true, client: { kind: "device", device: known } });
    expect(Object.isFrozen(result)).toBe(true);
    if (result.ok) expect(Object.isFrozen(result.client)).toBe(true);
  });

  test("a throwing index is device-unauthorized, never thrown", () => {
    const broken = {
      byCredentialHash: (): DeviceRecord => {
        throw new Error("boom");
      },
    };
    expect(authoriseMutationClient(headers({ [DEVICE_HEADER]: CREDENTIAL }), broken)).toEqual({
      ok: false,
      refusal: "device-unauthorized",
    });
  });

  test("throwing headers are device-unauthorized, never thrown", () => {
    const hostile = {
      has: () => true,
      get: () => {
        throw new Error("boom");
      },
    } as unknown as Headers;
    expect(authoriseMutationClient(hostile, index)).toEqual({ ok: false, refusal: "device-unauthorized" });
  });
});

describe("hasDeviceHeader", () => {
  test("true for any X-Pulse-Device value including empty; false when absent", () => {
    expect(hasDeviceHeader(headers({ [DEVICE_HEADER]: CREDENTIAL }))).toBe(true);
    expect(hasDeviceHeader(headers({ [DEVICE_HEADER]: "" }))).toBe(true);
    expect(hasDeviceHeader(headers({ "X-Pulse-Device": "x" }))).toBe(true);
    expect(hasDeviceHeader(headers({ authorization: `Bearer ${CREDENTIAL}` }))).toBe(false);
  });

  test("never throws", () => {
    const hostile = {
      has: () => {
        throw new Error("boom");
      },
    } as unknown as Headers;
    expect(hasDeviceHeader(hostile)).toBe(false);
  });
});

describe("isDeviceMutationAction", () => {
  test("the four phone actions are device actions; proposal.create is not", () => {
    expect([...DEVICE_MUTATION_ACTIONS]).toEqual(["ack.set", "ack.remove", "silence.create", "silence.expire"]);
    expect(Object.isFrozen(DEVICE_MUTATION_ACTIONS)).toBe(true);
    for (const a of DEVICE_MUTATION_ACTIONS) expect(isDeviceMutationAction(a)).toBe(true);
    expect(isDeviceMutationAction("proposal.create")).toBe(false);
  });
});

// ---------------------------------------------------------------------------------------------------------------
// The dispatcher with device clients: the real buildWriteRuntime pipeline over a real device registry.
// ---------------------------------------------------------------------------------------------------------------

const AM_SILENCE_ID = "3f1c9a2e-0000-4000-8000-0000000000aa";
const ACKS = "/api/mutations/acks";
const ACKS_REMOVE = "/api/mutations/acks/remove";
const SILENCES = "/api/mutations/silences";
const SILENCES_EXPIRE = "/api/mutations/silences/expire";
const PROPOSALS = "/api/mutations/proposals";
const FIRING = "fp-host-down";

function silenceBody(): Record<string, unknown> {
  return {
    fingerprint: FIRING,
    matchers: [{ name: "alertname", value: "HostDown" }, { name: "host", value: "web-01" }],
    endsAt: new Date(Date.now() + 3_600_000).toISOString(),
    rationale: "Planned maintenance on web-01",
  };
}

const PROPOSAL_BODY = {
  target: { kind: "host", id: "host:app-01" },
  changes: [{ field: "cadvisor", seen: false, proposed: true }],
  rationale: "Container metrics are needed for the new stack.",
};

/** A real device registry over a temp file, with one paired device holding {@link CREDENTIAL}. */
interface DeviceRegistry {
  readonly store: RegistryStore;
  /** Remove the paired device (operator revoke). */ revoke(): Promise<void>;
  cleanup(): Promise<void>;
}

async function pairedRegistry(): Promise<DeviceRegistry> {
  const dir = await mkdtemp(join(tmpdir(), "pulse-device-auth-"));
  const clock = createFakeClock(Date.parse("2026-11-01T00:00:00.000Z"));
  const store = await createDeviceStore(join(dir, "devices.json"), { clock, timers: createFakeTimers(clock) });
  const added = await store.mutate((devices) => ({ kind: "commit", devices: [...devices, known], result: null }) as const);
  if (!added.ok) throw new Error("could not pair the test device");
  return {
    store,
    async revoke() {
      const removed = await store.mutate(
        (devices) => ({ kind: "commit", devices: devices.filter((d) => d.id !== known.id), result: null }) as const,
        "revoked",
      );
      if (!removed.ok) throw new Error("could not revoke the test device");
    },
    async cleanup() {
      await rm(dir, { recursive: true, force: true });
    },
  };
}

describe("device clients through the buildWriteRuntime dispatcher", () => {
  let h: WriteRuntimeHarness | null = null;
  let reg: DeviceRegistry | null = null;
  let applied: AppliedMutation[] = [];
  let logSpy: Mock<typeof console.log>;

  beforeEach(() => {
    __resetMetricsForTest();
    applied = [];
    logSpy = spyOn(console, "log").mockImplementation(() => undefined);
  });
  afterEach(async () => {
    await h?.cleanup();
    await reg?.cleanup();
    h = null;
    reg = null;
    logSpy.mockRestore();
    __resetMetricsForTest();
  });

  interface HarnessOptions {
    readonly deviceIndex?: () => DeviceCredentialIndex | null;
    readonly onApplied?: (event: AppliedMutation) => void;
    readonly env?: Readonly<Record<string, string | undefined>>;
    readonly secret?: string | null;
  }

  async function harness(opts: HarnessOptions = {}): Promise<WriteRuntimeHarness> {
    reg = await pairedRegistry();
    const store = reg.store;
    h = await writeRuntimeFor({
      am: fakeAlertmanagerFetch([{ kind: "json", status: 200, body: { silenceID: AM_SILENCE_ID } }, { kind: "json", status: 200, body: {} }]),
      context: { cycle: { alerts: { value: makeAlertsPayload({ scenario: "mixed" }) } } as unknown as CycleState },
      deviceIndex: opts.deviceIndex ?? ((): DeviceCredentialIndex => store),
      onApplied: opts.onApplied ?? ((event): void => void applied.push(event)),
      ...(opts.env !== undefined ? { env: opts.env } : {}),
      ...(opts.secret !== undefined ? { secret: opts.secret } : {}),
    });
    return h;
  }

  function device(path: string, body: unknown, key: string, opts: TrustedRequestOptions = {}): MutationDispatchContext {
    return trustedRequest(path, body, { idempotencyKey: key, ...opts, headers: { [DEVICE_HEADER]: CREDENTIAL, ...opts.headers } });
  }

  interface Answer {
    readonly status: number;
    readonly headers: Headers;
    readonly body: Record<string, unknown>;
    readonly audit: Array<Record<string, unknown>>;
  }

  async function send(hh: WriteRuntimeHarness, ctx: MutationDispatchContext): Promise<Answer> {
    const res = await hh.dispatch(ctx);
    const requestId = res.headers.get("x-request-id");
    const body = (await res.json()) as Record<string, unknown>;
    const audit = (await hh.auditEvents())
      .filter((e) => e.requestId === requestId)
      .map((e) => e as unknown as Record<string, unknown>);
    return { status: res.status, headers: res.headers, body, audit };
  }

  function logsOf(event: string): Array<Record<string, unknown>> {
    return logSpy.mock.calls
      .map((c) => JSON.parse(String(c[0])) as Record<string, unknown>)
      .filter((l) => l["event"] === event);
  }

  function metric(line: string): number {
    const found = renderMetrics(getRuntimeStatus(), Date.now())
      .split("\n")
      .find((l) => l.startsWith(`${line} `));
    return found === undefined ? Number.NaN : Number(found.slice(line.length).trim());
  }
  const deviceMetric = (action: string, outcome: string): number =>
    metric(`pulse_web_device_mutations_total{action="${action}",outcome="${outcome}"}`);

  function expectRefusal(a: Answer, status: number, code: string, reason: string): void {
    expect(a.status).toBe(status);
    expect(a.body["code"]).toBe(code);
    expect((a.body["details"] as Record<string, unknown>)["reason"]).toBe(reason);
    expect(a.audit).toEqual([]);
  }

  describe("happy path: the four phone actions", () => {
    test("ack.set, ack.remove, silence.create and silence.expire succeed and audit client/deviceId on both phases", async () => {
      const hh = await harness();
      const rows: ReadonlyArray<[string, unknown, string, number]> = [
        [ACKS, { fingerprint: FIRING, note: "on it" }, "ack.set", 200],
        [ACKS_REMOVE, { fingerprint: FIRING }, "ack.remove", 200],
        [SILENCES, silenceBody(), "silence.create", 201],
        [SILENCES_EXPIRE, { silenceId: AM_SILENCE_ID }, "silence.expire", 200],
      ];
      for (const [i, [path, body, action, status]] of rows.entries()) {
        const a = await send(hh, device(path, body, `device-happy-000${i}`, { secFetchSite: null }));
        expect(a.status).toBe(status);
        expect(a.headers.get("idempotency-replayed")).toBeNull();
        expect(a.audit.map((e) => e["outcome"])).toEqual(["attempted", "succeeded"]);
        for (const e of a.audit) {
          expect(e["action"]).toBe(action);
          expect(e["details"]).toMatchObject({ client: "ios", deviceId: known.id });
        }
        expect(deviceMetric(action, "succeeded")).toBe(1);
        const line = logsOf("mutation_succeeded").at(-1)!;
        expect(line).toMatchObject({ action, client: "ios", deviceId: known.id });
      }
      expect(applied.map((e) => e.action)).toEqual(["ack.set", "ack.remove", "silence.create", "silence.expire"]);
    });

    test("the finalize fallback record (outcome details that cannot be encoded) still carries client/deviceId", async () => {
      const hh = await harness();
      const encode = auditEncoding.encodeAuditDetails;
      let calls = 0;
      // The first call encodes the attempted details; the second, for the outcome, reports a defect.
      const spy = spyOn(auditEncoding, "encodeAuditDetails").mockImplementation((raw) =>
        ++calls === 2 ? { ok: false, defect: "chunk-cap-exceeded", key: "note" } : encode(raw));
      try {
        const a = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-fallback-001"));
        expect(a.status).toBe(200);
        expect(calls).toBe(2);
        expect(a.audit.map((e) => e["outcome"])).toEqual(["attempted", "succeeded"]);
        for (const e of a.audit) expect(e["details"]).toMatchObject({ client: "ios", deviceId: known.id });
      } finally {
        spy.mockRestore();
      }
      expect(logsOf("mutation_internal_error").length).toBe(1);
    });

    test("Sec-Fetch-Site: same-origin passes for a device", async () => {
      const hh = await harness();
      const a = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-same-origin-1", { secFetchSite: "same-origin" }));
      expect(a.status).toBe(200);
    });

    test("a browser success writes no client/deviceId and logs no client", async () => {
      const hh = await harness();
      const a = await send(hh, trustedRequest(ACKS, { fingerprint: FIRING }, { idempotencyKey: "browser-ack-00001" }));
      expect(a.status).toBe(200);
      for (const e of a.audit) {
        expect(e["details"]).not.toHaveProperty("client");
        expect(e["details"]).not.toHaveProperty("deviceId");
      }
      expect(logsOf("mutation_succeeded").at(-1)).not.toHaveProperty("client");
      expect(deviceMetric("ack.set", "succeeded")).toBe(0);
    });
  });

  describe("refusals: status, code and details.reason; never audited", () => {
    test("no trusted identity → 403 untrusted-identity, counted as a device refusal", async () => {
      const hh = await harness();
      const a = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-no-identity-1", { identity: null }));
      expectRefusal(a, 403, "INVALID_REQUEST", "untrusted-identity");
      expect(metric(`pulse_web_device_mutation_refusals_total{reason="untrusted-identity"}`)).toBe(1);
      expect(logsOf("mutation_refused").at(-1)).toMatchObject({ reason: "untrusted-identity", client: "ios" });
    });

    test.each([
      ["empty", ""],
      ["malformed", "not-a-credential"],
      ["unknown", "Q".repeat(43)],
      ["comma-joined", `${CREDENTIAL}, ${CREDENTIAL}`],
    ])("%s X-Pulse-Device → 401 device-unauthorized", async (_name, value) => {
      const hh = await harness();
      const a = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-bad-cred-01", { headers: { [DEVICE_HEADER]: value } }));
      expectRefusal(a, 401, "UNAUTHORIZED", "device-unauthorized");
      expect(metric(`pulse_web_device_mutation_refusals_total{reason="device-unauthorized"}`)).toBe(1);
    });

    test("two X-Pulse-Device headers → 401 device-unauthorized", async () => {
      const hh = await harness();
      const ctx = device(ACKS, { fingerprint: FIRING }, "device-two-headers-1");
      ctx.request.headers.append(DEVICE_HEADER, CREDENTIAL);
      expectRefusal(await send(hh, ctx), 401, "UNAUTHORIZED", "device-unauthorized");
    });

    test("removing the device from the registry makes the next write 401 device-unauthorized", async () => {
      const hh = await harness();
      expect((await send(hh, device(ACKS, { fingerprint: FIRING }, "device-before-revoke"))).status).toBe(200);
      await reg!.revoke();
      const a = await send(hh, device(ACKS_REMOVE, { fingerprint: FIRING }, "device-after-revoke1"));
      expectRefusal(a, 401, "UNAUTHORIZED", "device-unauthorized");
    });

    test("push inactive (null index) → 401 device-unauthorized", async () => {
      const hh = await harness({ deviceIndex: () => null });
      expectRefusal(await send(hh, device(ACKS, { fingerprint: FIRING }, "device-push-off-001")), 401, "UNAUTHORIZED", "device-unauthorized");
    });

    test("a throwing deviceIndex → 401 device-unauthorized", async () => {
      const hh = await harness({
        deviceIndex: () => {
          throw new Error("index unavailable");
        },
      });
      expectRefusal(await send(hh, device(ACKS, { fingerprint: FIRING }, "device-index-throw1")), 401, "UNAUTHORIZED", "device-unauthorized");
    });

    test.each(["cross-site", "none"])("a valid device with Sec-Fetch-Site %s → 403 cross-origin", async (site) => {
      const hh = await harness();
      const a = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-cross-site-01", { secFetchSite: site }));
      expectRefusal(a, 403, "INVALID_REQUEST", "cross-origin");
    });

    test("a cross-site browser is refused 403 cross-origin, with or without Authorization: Bearer", async () => {
      const hh = await harness();
      for (const [i, extra] of [{}, { authorization: `Bearer ${CREDENTIAL}` }].entries()) {
        const ctx = trustedRequest(ACKS, { fingerprint: FIRING }, { idempotencyKey: `browser-cross-00${i}`, secFetchSite: "cross-site", headers: extra });
        expectRefusal(await send(hh, ctx), 403, "INVALID_REQUEST", "cross-origin");
      }
      expect(metric(`pulse_web_device_mutation_refusals_total{reason="cross-origin"}`)).toBe(0);
    });

    test("silence with Alertmanager down → 503 write-path-degraded", async () => {
      const hh = await harness({ env: { PULSE_ALERTMANAGER_URL: "http://user:pw@alertmanager.test:9093" } });
      expectRefusal(await send(hh, device(SILENCES, silenceBody(), "device-am-down-0001")), 503, "SOURCE_UNAVAILABLE", "write-path-degraded");
      expect(hh.am.calls).toHaveLength(0);
    });

    test("a non-store capability denial → 403 capability-false, counted as a device refusal", async () => {
      const hh = await harness();
      // The live rule only denies a trusted proxy-header identity for a store, so the denial is injected here.
      const granted = { silence: true, ack: true, proposeEstateEdit: true };
      const rule = spyOn(capabilityRule, "computeCapabilities").mockReturnValue({
        flags: { ...granted, ack: false },
        denials: { silence: null, ack: { kind: "identity" }, proposeEstateEdit: null },
      });
      try {
        const a = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-cap-false-001"));
        expect(rule).toHaveBeenCalledTimes(1);
        expectRefusal(a, 403, "INVALID_REQUEST", "capability-false");
      } finally {
        rule.mockRestore();
      }
      expect(metric(`pulse_web_device_mutation_refusals_total{reason="capability-false"}`)).toBe(1);
      expect(applied).toEqual([]);
    });

    test("a device proposal → 403 client-not-permitted (also with the proposals store degraded)", async () => {
      for (const secret of [undefined, null] as const) {
        const hh = await harness(secret === undefined ? {} : { secret });
        if (secret === null) expect(hh.write.writePath.snapshot().secret.ok).toBe(false);
        const a = await send(hh, device(PROPOSALS, PROPOSAL_BODY, "device-proposal-0001"));
        expectRefusal(a, 403, "INVALID_REQUEST", "client-not-permitted");
        expect(applied).toEqual([]);
        await h!.cleanup();
        await reg!.cleanup();
        h = null;
        reg = null;
      }
    });

    test("mode none: a device write is the router's 405 (no dispatcher)", async () => {
      const hh = await harness();
      const handler = createFetchHandler(hh.runtime, undefined);
      const ctx = device(ACKS, { fingerprint: FIRING }, "device-mode-none-001");
      const res = await handler(ctx.request, { peerIp: TRUSTED_PEER_IP, disableTimeout() {} });
      expect(res.status).toBe(405);
      expect(((await res.json()) as { code: string }).code).toBe("METHOD_NOT_ALLOWED");
      expect(await hh.auditEvents()).toEqual([]);
    });
  });

  describe("replay", () => {
    test("a device replay answers Idempotency-Replayed: true, counts device replayed, and fires no onApplied", async () => {
      const hh = await harness();
      const first = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-replay-00001"));
      expect(first.status).toBe(200);
      const auditLines = (await hh.auditEvents()).length;
      const again = await send(hh, device(ACKS, { fingerprint: FIRING }, "device-replay-00001"));
      expect(again.status).toBe(200);
      expect(again.headers.get("idempotency-replayed")).toBe("true");
      expect(again.headers.get("x-request-id")).toBe(first.headers.get("x-request-id"));
      expect((await hh.auditEvents()).length).toBe(auditLines); // a replay writes no audit line
      expect(deviceMetric("ack.set", "replayed")).toBe(1);
      expect(deviceMetric("ack.set", "succeeded")).toBe(1);
      expect(applied).toHaveLength(1);
      expect(logsOf("mutation_succeeded").at(-1)).toMatchObject({ replayed: true, client: "ios", deviceId: known.id });
    });

    test("the idempotency scope keys on identity.subject, not on the client", async () => {
      const hh = await harness();
      expect((await send(hh, device(ACKS, { fingerprint: FIRING }, "shared-key-0000001"))).status).toBe(200);
      const browser = await send(hh, trustedRequest(ACKS, { fingerprint: FIRING }, { idempotencyKey: "shared-key-0000001" }));
      expect(browser.headers.get("idempotency-replayed")).toBe("true");
      const other = await send(hh, device(ACKS, { fingerprint: FIRING }, "shared-key-0000001", { identity: "bob-example" }));
      expect(other.headers.get("idempotency-replayed")).toBeNull();
      expect(other.audit.map((e) => e["outcome"])).toEqual(["attempted", "succeeded"]);
      expect(applied).toHaveLength(2);
    });
  });

  describe("onApplied", () => {
    test("fires exactly once per non-replayed success for browser and device; never on failure or refusal", async () => {
      const hh = await harness();
      await send(hh, trustedRequest(ACKS, { fingerprint: FIRING }, { idempotencyKey: "applied-browser-01" }));
      await send(hh, device(ACKS_REMOVE, { fingerprint: FIRING }, "applied-device-0001"));
      expect(applied).toEqual([
        { action: "ack.set", fingerprint: FIRING, silence: null },
        { action: "ack.remove", fingerprint: FIRING, silence: null },
      ]);
      const failed = await send(hh, device(ACKS, { fingerprint: "fp-not-firing-anywhere" }, "applied-failed-0001"));
      expect(failed.audit.map((e) => e["outcome"])).toEqual(["attempted", "failed"]);
      expect(deviceMetric("ack.set", "failed")).toBe(1);
      await send(hh, device(ACKS, { fingerprint: FIRING }, "applied-refused-001", { secFetchSite: "cross-site" }));
      expect(applied).toHaveLength(2);
    });

    test("silence.create carries the created silence", async () => {
      const hh = await harness();
      const body = silenceBody();
      expect((await send(hh, device(SILENCES, body, "applied-silence-001"))).status).toBe(201);
      expect(applied).toEqual([{ action: "silence.create", fingerprint: FIRING, silence: { id: AM_SILENCE_ID, endsAt: body["endsAt"] as string } }]);
    });

    test("a throwing hook leaves the response unchanged and logs mutation_applied_hook_failed", async () => {
      const hh = await harness({
        onApplied: () => {
          throw new Error("hook broke");
        },
      });
      const a = await send(hh, device(ACKS, { fingerprint: FIRING }, "applied-throws-0001"));
      expect(a.status).toBe(200);
      expect((a.body["result"] as Record<string, unknown>)["fingerprint"]).toBe(FIRING);
      expect(a.audit.map((e) => e["outcome"])).toEqual(["attempted", "succeeded"]);
      const failed = logsOf("mutation_applied_hook_failed");
      expect(failed).toHaveLength(1);
      expect(failed[0]).toMatchObject({ ok: false, action: "ack.set", requestId: a.headers.get("x-request-id") });
    });
  });
});

// ---------------------------------------------------------------------------------------------------------------
// Browser golden matrix: a request without X-Pulse-Device must answer byte-for-byte the same whether push is
// inactive (`deviceIndex: () => null`) or a device is paired. Every combination runs against both compositions.
// ---------------------------------------------------------------------------------------------------------------

describe("browser golden matrix: responses are byte-identical with and without a device index", () => {
  const IDENTITIES = ["trusted", "untrusted"] as const;
  const ORIGINS = ["same-origin", "cross-site", "absent", "bearer"] as const;
  // "false": a trusted peer with no identity header, so every capability is false. The capability gate can never
  // report it for a browser: identity is checked first (step 3), so the row expects `untrusted-identity`.
  const CAPABILITIES = ["granted", "false", "degraded"] as const;
  const BODIES = ["valid", "invalid", "too-large"] as const;
  const KEYS = ["fresh", "replay", "conflict", "missing"] as const;
  const OUTCOMES = ["succeeded", "failed"] as const;

  const GONE_SILENCE_ID = "3f1c9a2e-0000-4000-8000-0000000000bb";
  const UPSTREAM_REFUSES = "Upstream refuses this window";
  interface Act {
    readonly path: string;
    readonly ok: () => unknown;
    readonly fail: () => unknown;
    /** A different valid body for the conflict prime. */ readonly alt: () => unknown;
    readonly status: number;
    readonly failed: readonly [number, string, string];
  }
  // Rotated across cases so each action meets every axis; ack.remove has no handler failure and is covered above.
  const ACTS: readonly Act[] = [
    { path: ACKS, ok: () => ({ fingerprint: FIRING }), fail: () => ({ fingerprint: "fp-not-firing-anywhere" }),
      alt: () => ({ fingerprint: FIRING, note: "other" }), status: 200, failed: [404, "TARGET_NOT_FOUND", "alert-not-firing"] },
    { path: SILENCES, ok: silenceBody, fail: () => ({ ...silenceBody(), rationale: UPSTREAM_REFUSES }),
      alt: () => ({ ...silenceBody(), rationale: "Another window" }), status: 201, failed: [502, "SOURCE_UNAVAILABLE", "upstream-upstream-status"] },
    { path: SILENCES_EXPIRE, ok: () => ({ silenceId: AM_SILENCE_ID }), fail: () => ({ silenceId: GONE_SILENCE_ID }),
      alt: () => ({ silenceId: AM_SILENCE_ID, rationale: "other" }), status: 200, failed: [404, "TARGET_NOT_FOUND", "silence-gone"] },
  ];

  // Frozen: the refusal statuses and codes a browser may see. Also pinned against REFUSAL_POLICY below.
  const EXPECTED_REFUSALS: Readonly<Partial<Record<RefusalReason, readonly [number, string]>>> = Object.freeze({
    "untrusted-identity": [403, "INVALID_REQUEST"],
    "cross-origin": [403, "INVALID_REQUEST"],
    "write-path-degraded": [503, "SOURCE_UNAVAILABLE"],
    "body-too-large": [413, "INVALID_REQUEST"],
    "missing-idempotency-key": [400, "INVALID_REQUEST"],
    "invalid-body": [400, "INVALID_REQUEST"],
    "idempotency-conflict": [409, "INVALID_REQUEST"],
  });

  interface Case {
    readonly identity: (typeof IDENTITIES)[number];
    readonly origin: (typeof ORIGINS)[number];
    readonly capability: (typeof CAPABILITIES)[number];
    readonly body: (typeof BODIES)[number];
    readonly key: (typeof KEYS)[number];
    readonly outcome: (typeof OUTCOMES)[number];
    readonly act: Act;
  }
  const CASES: Case[] = [];
  for (const capability of CAPABILITIES)
    for (const identity of IDENTITIES)
      for (const origin of ORIGINS)
        for (const body of BODIES)
          for (const key of KEYS)
            for (const outcome of OUTCOMES)
              CASES.push({ identity, origin, capability, body, key, outcome, act: ACTS[CASES.length % ACTS.length]! });

  /** Pipeline order: the first refusal that applies, else the handler's status. */
  function expected(c: Case): { status: number; code: string | null; reason: string | null } {
    const refusal = (r: RefusalReason): { status: number; code: string; reason: string } => {
      const [status, code] = EXPECTED_REFUSALS[r]!;
      return { status, code, reason: r };
    };
    if (c.identity === "untrusted" || c.capability === "false") return refusal("untrusted-identity");
    if (c.origin === "cross-site" || c.origin === "bearer") return refusal("cross-origin");
    if (c.capability === "degraded") return refusal("write-path-degraded");
    if (c.body === "too-large") return refusal("body-too-large");
    if (c.key === "missing") return refusal("missing-idempotency-key");
    if (c.body === "invalid") return refusal("invalid-body");
    if (c.key === "conflict") return refusal("idempotency-conflict");
    if (c.outcome === "succeeded") return { status: c.act.status, code: null, reason: null };
    const [status, code, reason] = c.act.failed;
    return { status, code, reason };
  }

  /** Alertmanager answering by request: one create rationale and one silence id fail. */
  function routedAlertmanager(): FakeAlertmanagerFetch {
    const fetch: FetchLike = async (input, init) => {
      const url = typeof input === "string" ? input : input instanceof URL ? input.href : input.url;
      const body = typeof init?.body === "string" ? init.body : "";
      if (body.includes(UPSTREAM_REFUSES)) return new Response(null, { status: 500 });
      if (url.includes(GONE_SILENCE_ID)) return new Response(null, { status: 404 });
      return Response.json(url.endsWith("/api/v2/silences") ? { silenceID: AM_SILENCE_ID } : {});
    };
    return { fetch, calls: [] };
  }

  function request(c: Case, key: string, bodyKind: Case["body"], body: unknown, clean = false): MutationDispatchContext {
    const opts: TrustedRequestOptions = { idempotencyKey: c.key === "missing" && !clean ? null : key };
    if (bodyKind === "too-large") Object.assign(opts, { rawBody: JSON.stringify({ pad: "x".repeat(MUTATION_BODY_MAX_BYTES) }) });
    if (clean) return trustedRequest(c.act.path, body, opts);
    if (c.identity === "untrusted") Object.assign(opts, { peerIp: UNTRUSTED_PEER_IP });
    if (c.capability === "false") Object.assign(opts, { identity: null });
    if (c.origin === "cross-site") Object.assign(opts, { secFetchSite: "cross-site" });
    if (c.origin === "absent") Object.assign(opts, { secFetchSite: null, headers: { origin: `http://${TEST_HOST}` } });
    if (c.origin === "bearer") Object.assign(opts, { secFetchSite: "cross-site", headers: { authorization: `Bearer ${CREDENTIAL}` } });
    return trustedRequest(c.act.path, body, opts);
  }

  interface Captured {
    readonly status: number;
    readonly headers: string;
    readonly body: string;
    readonly audit: string;
    readonly logs: string;
  }

  let logSpy: Mock<typeof console.log>;
  beforeEach(() => {
    setSystemTime(new Date("2026-11-01T12:00:00.000Z"));
    __resetMetricsForTest();
    logSpy = spyOn(console, "log").mockImplementation(() => undefined);
  });
  afterEach(() => {
    logSpy.mockRestore();
    __resetMetricsForTest();
    setSystemTime();
  });

  async function runMatrix(composition: "null" | "populated"): Promise<{ cases: Captured[][]; metrics: string; applied: AppliedMutation[] }> {
    __resetMetricsForTest();
    const reg = composition === "populated" ? await pairedRegistry() : null;
    let indexCalls = 0;
    const deviceIndex = (): DeviceCredentialIndex | null => (indexCalls++, reg?.store ?? null);
    const applied: AppliedMutation[] = [];
    // Request ids are random: number them in order of first appearance, so replay-shares-id survives normalising.
    const ids = new Map<string, string>();
    const norm = (text: string): string =>
      text.replace(/[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}/g, (id) => {
        if (id === AM_SILENCE_ID || id === GONE_SILENCE_ID) return id;
        if (!ids.has(id)) ids.set(id, `<request-id-${ids.size}>`);
        return ids.get(id)!;
      });
    const cases: Captured[][] = [];
    let n = 0;
    for (const capability of CAPABILITIES) {
      const hh = await writeRuntimeFor({
        am: routedAlertmanager(),
        context: { cycle: { alerts: { value: makeAlertsPayload({ scenario: "mixed" }) } } as unknown as CycleState },
        deviceIndex,
        onApplied: (e) => void applied.push(e),
      });
      if (capability === "degraded") hh.write.writePath.markFailed("audit", "write-failed");
      try {
        for (const c of CASES.filter((x) => x.capability === capability)) {
          const key = `golden-key-${String((n += 1)).padStart(6, "0")}`;
          const body = c.outcome === "succeeded" ? c.act.ok() : c.act.fail();
          const payload = c.body === "invalid" ? { ...(body as object), unexpected: true } : body;
          const steps: MutationDispatchContext[] = [];
          if (c.key === "replay") steps.push(request(c, key, c.body, payload, true));
          if (c.key === "conflict") steps.push(request(c, key, "valid", c.act.alt(), true));
          steps.push(request(c, key, c.body, payload));
          const captured: Captured[] = [];
          for (const ctx of steps) {
            const auditBefore = (await hh.auditEvents()).length;
            const logsBefore = logSpy.mock.calls.length;
            const res = await hh.dispatch(ctx);
            const text = await res.text();
            captured.push({
              status: res.status,
              headers: norm(JSON.stringify([...res.headers.entries()].sort())),
              body: norm(text),
              audit: norm(JSON.stringify((await hh.auditEvents()).slice(auditBefore))),
              logs: norm(logSpy.mock.calls.slice(logsBefore).map((l) => String(l[0])).filter((l) => l.includes('"event":"mutation_')).join("\n")),
            });
          }
          const last = captured.at(-1)!;
          const want = expected(c);
          const label = JSON.stringify({ ...c, act: c.act.path, composition });
          const parsed = JSON.parse(last.body) as { code?: string; details?: { reason?: string } };
          expect({ label, status: last.status, code: parsed.code ?? null, reason: parsed.details?.reason ?? null }).toEqual({ label, ...want });
          if (c.key === "replay" && want.code === null) expect(last.headers).toContain('["idempotency-replayed","true"]');
          for (const step of captured) expect(`${step.audit}${step.logs}`).not.toMatch(/"(client|deviceId)"/);
          cases.push(captured);
        }
      } finally {
        await hh.cleanup();
      }
    }
    await reg?.cleanup();
    expect(indexCalls).toBe(0); // a browser request never consults the device index
    const metrics = renderMetrics(getRuntimeStatus(), Date.now());
    expect(metrics.split("\n").filter((l) => l.startsWith("pulse_web_device_") && !/ 0$/.test(l))).toEqual([]);
    return { cases, metrics: metrics.split("\n").filter((l) => l.startsWith("pulse_web_mutation")).join("\n"), applied };
  }

  test("the frozen refusal table matches REFUSAL_POLICY", () => {
    for (const [reason, [status, code]] of Object.entries(EXPECTED_REFUSALS)) {
      expect(REFUSAL_POLICY[reason as RefusalReason]).toMatchObject({ status, code });
    }
  });

  test(`all ${CASES.length} combinations answer identically with a null and a populated device index`, async () => {
    expect(CASES).toHaveLength(2 * 4 * 3 * 3 * 4 * 2);
    const withoutDevices = await runMatrix("null");
    const withDevice = await runMatrix("populated");
    expect(withDevice.cases).toHaveLength(CASES.length);
    for (const [i, c] of CASES.entries()) {
      expect({ case: c, captured: withDevice.cases[i] }).toEqual({ case: c, captured: withoutDevices.cases[i] });
    }
    expect(withDevice.metrics).toBe(withoutDevices.metrics);
    expect(withDevice.applied).toEqual(withoutDevices.applied);
    expect(withDevice.applied.length).toBeGreaterThan(0);
  }, 120_000);

  test("Authorization: Bearer <43 chars> with Sec-Fetch-Site: cross-site and no X-Pulse-Device is 403 cross-origin", () => {
    const bearer = CASES.filter((c) => c.origin === "bearer" && c.identity === "trusted" && c.capability === "granted");
    expect(bearer.length).toBeGreaterThan(0);
    for (const c of bearer) expect(expected(c)).toEqual({ status: 403, code: "INVALID_REQUEST", reason: "cross-origin" });
    expect(CREDENTIAL).toHaveLength(43);
  });
});

describe("appliedMutationFor", () => {
  test("fingerprint and silence for each of the five actions", () => {
    const silence = { silenceId: AM_SILENCE_ID, endsAt: "2026-09-28T14:00:00.000Z" };
    const rows: ReadonlyArray<[MutationAction, unknown, unknown, AppliedMutation]> = [
      ["ack.set", { fingerprint: "fp-1", note: "x" }, { fingerprint: "fp-1" }, { action: "ack.set", fingerprint: "fp-1", silence: null }],
      ["ack.remove", { fingerprint: "fp-2" }, { fingerprint: "fp-2", removed: true }, { action: "ack.remove", fingerprint: "fp-2", silence: null }],
      ["silence.create", { fingerprint: "fp-3" }, silence, { action: "silence.create", fingerprint: "fp-3", silence: { id: AM_SILENCE_ID, endsAt: silence.endsAt } }],
      ["silence.expire", { silenceId: AM_SILENCE_ID }, { silenceId: AM_SILENCE_ID }, { action: "silence.expire", fingerprint: null, silence: null }],
      ["proposal.create", PROPOSAL_BODY, { proposalId: "p-1" }, { action: "proposal.create", fingerprint: null, silence: null }],
    ];
    for (const [action, body, result, expected] of rows) {
      const event = appliedMutationFor(action, body, result);
      expect(event).toEqual(expected);
      expect(Object.isFrozen(event)).toBe(true);
      if (event.silence !== null) expect(Object.isFrozen(event.silence)).toBe(true);
    }
  });
});
