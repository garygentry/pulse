// Phone mutation client classification: the X-Pulse-Device header decides browser vs device, the credential is
// checked against the device index, and Sec-Fetch-Site gates device requests. Every failure is the same frozen value.
import { describe, expect, test } from "bun:test";
import {
  authoriseMutationClient,
  DEVICE_HEADER,
  DEVICE_MUTATION_ACTIONS,
  hasDeviceHeader,
  isDeviceMutationAction,
} from "../src/server/mutations/client-auth.js";
import type { DeviceRecord } from "../src/server/push/registry/schema.js";
import { hashCredential } from "../src/server/push/secrets.js";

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
