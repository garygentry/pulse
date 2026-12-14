// packages/web-data/src/wire/session.ts — browser-safe session contract
// (01-core-definitions.md §8; widened in M2 with capabilities). Exposes the resolved minimized
// identity (or null when disabled/untrusted/invalid), the configured authentication mode, and the three
// capability flags, which are `boolean` and true only in proxy-header mode with a trusted identity and a
// healthy write path (REQ-AUTHZ-02). Under verbatimModuleSyntax the type imports are erased; the only runtime
// value is the frozen `DEVICE_WRITE_DENIALS` literal.

import type { ServerCapability } from "../contract/capabilities.js";
import type { ContractVersion } from "../contract/version.js";
import type { AuthMode } from "../identity/config.js";
import type { Identity } from "../identity/resolve.js";

/** Capability flags reported by /api/session; true only per REQ-AUTHZ-02. */
export interface SessionCapabilities {
  /** Create/expire silences. */ readonly silence: boolean;
  /** Acknowledge/unacknowledge alerts. */ readonly ack: boolean;
  /** Submit estate-edit proposals. */ readonly proposeEstateEdit: boolean;
}

/** Contract handshake carried on GET /api/session: the contract version plus the server's capabilities. */
export interface ContractHandshake extends ContractVersion {
  /** Server capabilities currently available, sorted ascending (code-unit). Clients ignore unknown names. */
  readonly capabilities: readonly ServerCapability[];
}

/**
 * Why a device's phone writes are unavailable. Open on the wire: a client that does not know a value treats it as
 * `"write-path-degraded"`.
 */
export type DeviceWriteDenial =
  | "device-unrecognised"
  | "auth-mode-none"
  | "no-trusted-identity"
  | "push-inactive"
  | "write-path-degraded"
  | "capability-false";

/** Every `DeviceWriteDenial`, in declaration order. Drives the session device fixtures and Swift parity. */
export const DEVICE_WRITE_DENIALS: readonly DeviceWriteDenial[] = Object.freeze([
  "device-unrecognised", "auth-mode-none", "no-trusted-identity", "push-inactive", "write-path-degraded",
  "capability-false",
] as const);

/** Compile-time completeness check: a DeviceWriteDenial missing here fails typecheck. */
const _deviceDenialsComplete: Record<DeviceWriteDenial, true> = {
  "device-unrecognised": true, "auth-mode-none": true, "no-trusted-identity": true, "push-inactive": true,
  "write-path-degraded": true, "capability-false": true,
};
void _deviceDenialsComplete;

/** Per-request write verdict for the device that sent `X-Pulse-Device`. A hint, never authority. */
export interface SessionDevice {
  /** True when the credential resolved to a live device record. */
  readonly recognised: boolean;
  /** The device id (`DEVICE_ID_PATTERN`, `dev_…`) when recognised, else null. */
  readonly id: string | null;
  /** Per-write availability for this device and this request's identity. */
  readonly writes: {
    /** Acknowledge and remove acknowledgement. */ readonly ack: boolean;
    /** Create and expire silence. */ readonly silence: boolean;
  };
  /** Null exactly when both writes are true. */
  readonly denial: DeviceWriteDenial | null;
}

/**
 * Response body for `/api/session`. Every capability is false unless the server runs in proxy-header
 * mode, the request carries a trusted identity, and the capability's write-path stores are healthy.
 */
export interface SessionPayload {
  /** Resolved request identity, or null when disabled/untrusted/invalid. */ readonly identity: Identity | null;
  /** Configured authentication mode. */ readonly authMode: AuthMode;
  /** Per-capability flags; all false unless proxy-header mode, trusted identity and healthy stores. */
  readonly capabilities: SessionCapabilities;
  /** Contract handshake: the contract version this server speaks plus its currently available capabilities. */
  readonly contract: ContractHandshake;
  /** Present only when the request carried `X-Pulse-Device`. Absent otherwise, so the body is byte-identical to 1.1. */
  readonly device?: SessionDevice;
}
