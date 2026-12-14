// apps/web/src/server/mutations/client-auth.ts — who sent a mutation request: a browser or a paired phone.
//
// A request without an X-Pulse-Device header is a browser request and keeps the browser pipeline unchanged. A request
// with the header is a device request: the credential is checked first, then Sec-Fetch-Site. Every function here is
// pure: it never throws, never logs and never counts, and every result is frozen.

import { authoriseDevice, type DeviceCredentialIndex } from "../push/auth.js";
import type { MutationAction } from "./registry.js";

/** A registered device record, derived from the index so this module needs only one edge into push/. */
type DeviceRecord = NonNullable<ReturnType<DeviceCredentialIndex["byCredentialHash"]>>;

/** The header that carries the device credential on phone writes and on the session handshake. */
export const DEVICE_HEADER = "x-pulse-device";

/** The four actions a device client may perform. `proposal.create` is excluded. */
export const DEVICE_MUTATION_ACTIONS = Object.freeze(["ack.set", "ack.remove", "silence.create", "silence.expire"] as const);
/** One of the four phone actions. */
export type DeviceMutationAction = (typeof DEVICE_MUTATION_ACTIONS)[number];

/** Who sent a mutation request. */
export type MutationClient =
  | {
      /** A browser (no X-Pulse-Device header). */
      readonly kind: "browser";
    }
  | {
      /** A paired phone with a valid credential. */
      readonly kind: "device";
      /** The registered device the credential belongs to. */
      readonly device: DeviceRecord;
    };

/** Result of {@link authoriseMutationClient}. */
export type MutationClientResult =
  | {
      /** The client is admitted to the rest of the pipeline. */
      readonly ok: true;
      /** The classified client. */
      readonly client: MutationClient;
    }
  | {
      /** The request is refused. */
      readonly ok: false;
      /** Why the request is refused. */
      readonly refusal: "device-unauthorized" | "cross-origin";
    };

/** Notification after a succeeded device or browser write; feeds the Live Activity nudge. */
export interface AppliedMutation {
  /** The action that was applied. */
  readonly action: MutationAction;
  /** The alert fingerprint for ack and silence-create writes; null otherwise. */
  readonly fingerprint: string | null;
  /** The created silence for `silence.create`; null otherwise. */
  readonly silence: { readonly id: string; readonly endsAt: string } | null;
}

/** True when the request carries an X-Pulse-Device header at all (any value, including empty). Never throws. */
export function hasDeviceHeader(headers: Headers): boolean {
  try {
    return headers.has(DEVICE_HEADER);
  } catch {
    return false;
  }
}

/** True for the four phone actions; `proposal.create` gives false. */
export function isDeviceMutationAction(action: MutationAction): action is DeviceMutationAction {
  return (DEVICE_MUTATION_ACTIONS as readonly string[]).includes(action);
}

const BROWSER: MutationClientResult = Object.freeze({ ok: true, client: Object.freeze({ kind: "browser" }) });
const DEVICE_UNAUTHORIZED: MutationClientResult = Object.freeze({ ok: false, refusal: "device-unauthorized" });
const CROSS_ORIGIN: MutationClientResult = Object.freeze({ ok: false, refusal: "cross-origin" });

/**
 * Classify the request's client.
 *
 * 1. No X-Pulse-Device header → browser. `Authorization` is never read here.
 * 2. Header present but no device index (push inactive) → device-unauthorized.
 * 3. Header present but empty, malformed, repeated, comma-joined, unknown or revoked → device-unauthorized.
 * 4. Valid credential with Sec-Fetch-Site present and not "same-origin" → cross-origin.
 * 5. Otherwise → device.
 * 6. Any internal failure fails closed → device-unauthorized.
 *
 * @param headers - The request headers.
 * @param index   - The device credential index, or null when push is not active.
 * @returns A frozen classification or refusal.
 */
export function authoriseMutationClient(headers: Headers, index: DeviceCredentialIndex | null): MutationClientResult {
  try {
    if (!headers.has(DEVICE_HEADER)) return BROWSER;
    if (index === null) return DEVICE_UNAUTHORIZED;
    const auth = authoriseDevice(headers, index, { scheme: "x-pulse-device" });
    if (!auth.ok) return DEVICE_UNAUTHORIZED;
    const site = headers.get("sec-fetch-site");
    if (site !== null && site !== "same-origin") return CROSS_ORIGIN;
    return Object.freeze({ ok: true, client: Object.freeze({ kind: "device", device: auth.device }) });
  } catch {
    return DEVICE_UNAUTHORIZED;
  }
}
