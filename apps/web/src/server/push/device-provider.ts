// apps/web/src/server/push/device-provider.ts — process-wide device-index seam for GET /api/session.
//
// Routes receive only `ServerContext`, which carries no push state, so `/api/session` reads the live device index
// through this module-level provider (the same pattern as mutations/session-provider.ts). The default (no provider)
// reports `push-inactive` for any request that sends X-Pulse-Device. The credential value is never logged and never
// becomes a metric label.

import type { AuthMode, Identity } from "@pulse/web-data/identity";
import type { DeviceWriteDenial, SessionDevice } from "@pulse/web-data/wire";

import { computeCapabilities, type CapabilityDenial } from "../mutations/capabilities.js";
import { DEVICE_HEADER } from "../mutations/client-auth.js";
import { currentWritePathSnapshot } from "../mutations/session-provider.js";
import { authoriseDevice, type DeviceCredentialIndex } from "./auth.js";

/** What the session route needs from push. Installed by index.ts in every auth mode. */
export interface SessionDeviceProvider {
  /** The live index when push is active, else null. */
  deviceIndex(): DeviceCredentialIndex | null;
}

let provider: SessionDeviceProvider | null = null;

/** Install the provider (at bootstrap), or clear it with `null`. */
export function setSessionDeviceProvider(next: SessionDeviceProvider | null): void {
  provider = next;
}

/** Test seam ≡ setSessionDeviceProvider(null); suites that install a provider call it in `afterEach`. */
export function resetSessionDeviceProvider(): void {
  provider = null;
}

/** The fail-closed block returned when anything inside {@link currentSessionDevice} throws. */
const FAIL_CLOSED: SessionDevice = Object.freeze({
  recognised: false,
  id: null,
  writes: Object.freeze({ ack: false, silence: false }),
  denial: "device-unrecognised",
});

/** Inputs to {@link sessionDeviceFrom}: everything the denial table reads. */
export interface SessionDeviceInputs {
  /** `config.identity.mode`. */
  readonly authMode: AuthMode;
  /** True when a device index was available (push active). */
  readonly indexPresent: boolean;
  /** The device id when the credential resolved to a device, else null. */
  readonly deviceId: string | null;
  /** The request's trusted identity, or null. */
  readonly identity: Identity | null;
  /** Ack/silence flags and their first denials, as computed by the web's capability rule. */
  readonly capabilities: {
    readonly flags: { readonly ack: boolean; readonly silence: boolean };
    readonly denials: { readonly ack: CapabilityDenial | null; readonly silence: CapabilityDenial | null };
  };
}

/**
 * The pure denial table: builds the frozen device block from already-resolved inputs. The first matching row wins:
 * auth-mode-none > push-inactive > device-unrecognised > no-trusted-identity > (both writes → null) >
 * write-path-degraded (a store denial) > capability-false. `denial` is null exactly when both writes are true.
 */
export function sessionDeviceFrom(inputs: SessionDeviceInputs): SessionDevice {
  const recognised = inputs.indexPresent && inputs.deviceId !== null;
  const ok = recognised && inputs.authMode === "proxy-header" && inputs.identity !== null;
  const writes = Object.freeze({
    ack: ok && inputs.capabilities.flags.ack,
    silence: ok && inputs.capabilities.flags.silence,
  });
  const { denials } = inputs.capabilities;
  let denial: DeviceWriteDenial | null;
  if (inputs.authMode !== "proxy-header") denial = "auth-mode-none";
  else if (!inputs.indexPresent) denial = "push-inactive";
  else if (!recognised) denial = "device-unrecognised";
  else if (inputs.identity === null) denial = "no-trusted-identity";
  else if (writes.ack && writes.silence) denial = null;
  else if (denials.ack?.kind === "store" || denials.silence?.kind === "store") denial = "write-path-degraded";
  else denial = "capability-false";
  // Keep the invariant even for inconsistent inputs: a null denial requires both writes.
  if (denial !== null && writes.ack && writes.silence) denial = "capability-false";
  return Object.freeze({ recognised, id: recognised ? inputs.deviceId : null, writes, denial });
}

/**
 * The `device` member for this request, or `undefined` when no X-Pulse-Device header was sent (member absent,
 * response byte-identical to a request without it). Never throws: any internal failure (a throwing provider included)
 * yields an unrecognised block with denial "device-unrecognised" (fail closed; a session read never fails because of a credential).
 *
 * @param headers  - The request headers.
 * @param identity - The request's trusted identity, or null.
 * @param authMode - `config.identity.mode`.
 */
export function currentSessionDevice(
  headers: Headers,
  identity: Identity | null,
  authMode: AuthMode,
): SessionDevice | undefined {
  try {
    if (!headers.has(DEVICE_HEADER)) return undefined;
    // A throwing provider falls through to the outer catch: fail closed, not push-inactive.
    const index: DeviceCredentialIndex | null = provider?.deviceIndex() ?? null;
    const auth = index === null ? null : authoriseDevice(headers, index, { scheme: "x-pulse-device" });
    const { flags, denials } = computeCapabilities(identity, authMode, currentWritePathSnapshot());
    return sessionDeviceFrom({
      authMode,
      indexPresent: index !== null,
      deviceId: auth?.ok === true ? auth.device.id : null,
      identity,
      capabilities: { flags, denials: { ack: denials.ack, silence: denials.silence } },
    });
  } catch {
    return FAIL_CLOSED;
  }
}
