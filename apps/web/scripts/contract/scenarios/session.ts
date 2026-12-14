// Session fixtures. Every session body is the real `/api/session` handler's output.

import {
  DEVICE_ID_PATTERN,
  LIVE_ACTIVITY_CAPABILITY,
  PUSH_CAPABILITY,
  registerCapabilityProvider,
  unregisterCapabilityProvider,
  WRITES_CAPABILITY,
} from "@pulse/web-data/contract";
import type { AuthMode, Identity } from "@pulse/web-data/identity";
import { DEVICE_WRITE_DENIALS, type DeviceWriteDenial } from "@pulse/web-data/wire";

import { setWritePathProvider } from "../../../src/server/mutations/session-provider.js";
import type { WritePathSnapshot } from "../../../src/server/mutations/write-path.js";
import {
  resetSessionDeviceProvider,
  sessionDeviceFrom,
  type SessionDeviceProvider,
  setSessionDeviceProvider,
} from "../../../src/server/push/device-provider.js";
import { sessionRoute } from "../../../src/server/routes/session.js";
import { ContractToolError } from "../errors.js";
import {
  createStubPushRuntime,
  createStubWriteRuntime,
  errorEnvelopeBody,
  FIXTURE_IDENTITY_HEADER,
  responseBody,
  stubContext,
  stubRouteRequest,
} from "../stub-context.js";
import { jsonFixture, jsonObject, utf8OfBytes } from "./common.js";
import type { ScenarioModule } from "./index.js";

/** Identity header values are bounded at this many UTF-8 bytes by the identity resolver. */
const IDENTITY_VALUE_MAX_BYTES = 256;

const STORE_OK = { ok: true, reason: null } as const;
/** Every write-path store healthy: the state in which a trusted identity holds every capability. */
const HEALTHY_WRITE_PATH = {
  audit: STORE_OK,
  acks: STORE_OK,
  proposals: STORE_OK,
  secret: STORE_OK,
  alertmanager: STORE_OK,
} satisfies WritePathSnapshot;

const OPERATOR = {
  subject: "user-0001",
  displayName: "Example Operator",
  source: "proxy-header",
} satisfies Identity;

const LONGEST_IDENTITY = {
  subject: utf8OfBytes(IDENTITY_VALUE_MAX_BYTES),
  displayName: utf8OfBytes(IDENTITY_VALUE_MAX_BYTES),
  source: "proxy-header",
} satisfies Identity;

/** What one session call is made with. */
export interface SessionCall {
  /** Default null. */
  readonly identity?: Identity | null;
  /** Default "none". */
  readonly authMode?: AuthMode;
  /** Install a healthy write path for the call, so capabilities are granted. Default false. */
  readonly healthyWritePath?: boolean;
  /** Register an always-available `push` capability provider for the call. Default false. */
  readonly pushCapability?: boolean;
  /**
   * Default null (no X-Pulse-Device header, no device provider). When set, the call sends `credential` as
   * X-Pulse-Device while the session device provider reads `deviceIndex`.
   */
  readonly device?: SessionCallDevice | null;
}

/** The device side of one {@link SessionCall}. */
export interface SessionCallDevice {
  /** The X-Pulse-Device value. */
  readonly credential: string;
  /** The live device index the provider reports (null while push is inactive). */
  readonly deviceIndex: SessionDeviceProvider["deviceIndex"];
}

/** Call the real session handler and return its decoded 200 body. */
export async function sessionBody(call: SessionCall = {}): Promise<unknown> {
  if (call.healthyWritePath === true) setWritePathProvider(() => HEALTHY_WRITE_PATH);
  if (call.pushCapability === true) registerCapabilityProvider(PUSH_CAPABILITY, () => true);
  const device = call.device ?? null;
  if (device !== null) setSessionDeviceProvider({ deviceIndex: device.deviceIndex });
  try {
    const context = stubContext({
      identity: call.identity ?? null,
      ...(call.authMode !== undefined ? { authMode: call.authMode } : {}),
    });
    const request = stubRouteRequest("/api/session", device === null ? {} : { "x-pulse-device": device.credential });
    return await responseBody(await sessionRoute.handler(request, context), 200);
  } finally {
    setWritePathProvider(null);
    if (call.pushCapability === true) unregisterCapabilityProvider(PUSH_CAPABILITY);
    if (device !== null) resetSessionDeviceProvider();
  }
}

/** Guard: the trusted, healthy call must grant every capability, or the fixture would mislabel itself. */
function assertAllCapabilities(body: unknown, scenario: string): void {
  const flags = Object.values(jsonObject(jsonObject(body, `session/${scenario}`).capabilities, `session/${scenario}`));
  if (flags.length === 0 || flags.some((flag) => flag !== true)) {
    throw new ContractToolError("SCENARIO_INVALID", `session/${scenario}`, "expected every session capability to be true");
  }
}

/**
 * The session as a paired phone sees it while the ack store has failed: a trusted identity, an active push gateway,
 * a recognised device and a non-null `device.denial` (`write-path-degraded`), so every optional member is present.
 */
async function degradedDeviceSessionBody(): Promise<unknown> {
  const subject = "session/all-optional";
  const stub = await createStubWriteRuntime({ degraded: "acks" });
  try {
    const body = await responseBody(await stub.session({ "x-pulse-device": stub.credential }), 200);
    const device = jsonObject(jsonObject(body, subject).device, subject);
    if (device.recognised !== true || device.id !== stub.deviceId || device.denial !== "write-path-degraded") {
      throw new ContractToolError("SCENARIO_INVALID", subject, "expected a recognised device denied write-path-degraded");
    }
    return body;
  } finally {
    await stub.close();
  }
}

/** A well-formed X-Pulse-Device value that no server issued. */
const UNRECOGNISED_CREDENTIAL = "A".repeat(43);

/** The `device` member of a session body. */
interface DeviceBlock {
  readonly recognised: boolean;
  readonly id: string | null;
  readonly writes: { readonly ack: boolean; readonly silence: boolean };
  readonly denial: DeviceWriteDenial | null;
}

/**
 * Guard: the body carries a self-consistent `device` block. `denial` is null exactly when both writes are true; an
 * unrecognised device has no id and a non-null denial; `device-unrecognised` implies unrecognised; a non-null id matches
 * DEVICE_ID_PATTERN.
 *
 * @throws {ContractToolError} SCENARIO_INVALID when any of these fails
 */
function assertSessionDevice(body: unknown, subject: string): DeviceBlock {
  const device = jsonObject(jsonObject(body, subject).device, subject);
  const writes = jsonObject(device.writes, subject);
  const fail = (why: string): never => {
    throw new ContractToolError("SCENARIO_INVALID", subject, why);
  };
  if (typeof device.recognised !== "boolean") fail("device.recognised is not a boolean");
  if (typeof writes.ack !== "boolean" || typeof writes.silence !== "boolean") fail("device.writes are not booleans");
  if (device.id !== null && (typeof device.id !== "string" || !DEVICE_ID_PATTERN.test(device.id))) {
    fail("device.id does not match DEVICE_ID_PATTERN");
  }
  if (device.denial !== null && !(DEVICE_WRITE_DENIALS as readonly unknown[]).includes(device.denial)) {
    fail("device.denial is not a DEVICE_WRITE_DENIALS member");
  }
  if ((device.denial === null) !== (writes.ack === true && writes.silence === true)) {
    fail("device.denial must be null exactly when both writes are true");
  }
  // Precedence puts auth-mode-none and push-inactive ahead of device-unrecognised, so an unrecognised device may carry
  // either of those instead; it never carries an id or a null denial.
  if (device.recognised === false && (device.id !== null || device.denial === null)) {
    fail("an unrecognised device must have a null id and a non-null denial");
  }
  if (device.recognised === true && device.id === null) fail("a recognised device must carry its id");
  if (device.denial === "device-unrecognised" && device.recognised !== false) {
    fail("denial device-unrecognised requires recognised false");
  }
  return device as unknown as DeviceBlock;
}

/** One device session read through a fresh write stub runtime, closed before this returns. */
async function stubDeviceSession(
  options: Parameters<typeof createStubWriteRuntime>[0],
  headers: (stub: { readonly credential: string }) => Readonly<Record<string, string | null>>,
  check?: (body: unknown, stub: { readonly deviceId: string }) => void,
): Promise<unknown> {
  const stub = await createStubWriteRuntime(options);
  try {
    const body = await responseBody(await stub.session(headers(stub)), 200);
    check?.(body, stub);
    return body;
  } finally {
    await stub.close();
  }
}

/** The session as a paired phone sees it with everything healthy: a recognised device that may ack and silence. */
async function writesAvailableSessionBody(): Promise<{ readonly body: unknown; readonly deviceId: string }> {
  const subject = "session/device-writes-available";
  let deviceId = "";
  const body = await stubDeviceSession({}, (stub) => ({ "x-pulse-device": stub.credential }), (b, stub) => {
    const device = assertSessionDevice(b, subject);
    if (!device.recognised || device.id !== stub.deviceId || device.denial !== null) {
      throw new ContractToolError("SCENARIO_INVALID", subject, "expected a recognised device with both writes available");
    }
    deviceId = stub.deviceId;
  });
  return { body, deviceId };
}

/**
 * One body per `DEVICE_WRITE_DENIALS` member, keyed by the member. A member without a producer here fails generation,
 * so a new denial cannot ship without its fixture.
 */
async function deviceDenialBodies(
  writesAvailable: { readonly body: unknown; readonly deviceId: string },
  writePathDegraded: unknown,
): Promise<ReadonlyMap<DeviceWriteDenial, unknown>> {
  const identityHeader = FIXTURE_IDENTITY_HEADER.toLowerCase();
  const producers: Readonly<Record<DeviceWriteDenial, () => Promise<unknown>>> = {
    // A well-formed credential no server issued.
    "device-unrecognised": () =>
      stubDeviceSession({}, () => ({ "x-pulse-device": UNRECOGNISED_CREDENTIAL })),
    // The server runs without a trusted proxy: the paired device is still recognised, but no write is possible.
    "auth-mode-none": () =>
      stubDeviceSession({ authMode: "none" }, (stub) => ({ "x-pulse-device": stub.credential })),
    // Proxy-header mode, but the request carries no identity header.
    "no-trusted-identity": () =>
      stubDeviceSession({}, (stub) => ({ "x-pulse-device": stub.credential, [identityHeader]: null })),
    // A misconfigured push gateway has no device index, so no credential can be recognised.
    "push-inactive": async () => {
      const push = await createStubPushRuntime({ state: "misconfigured", authMode: "proxy-header" });
      try {
        return await sessionBody({
          authMode: "proxy-header",
          healthyWritePath: true,
          identity: OPERATOR,
          device: { credential: UNRECOGNISED_CREDENTIAL, deviceIndex: () => push.runtime.deviceIndex() },
        });
      } finally {
        await push.close();
      }
    },
    // The ack store has failed (the all-optional body).
    "write-path-degraded": () => Promise.resolve(structuredClone(writePathDegraded)),
    // Unreachable through the route: with proxy-header mode and a trusted identity, the capability rule emits only
    // store denials, which map to write-path-degraded. The body is the writes-available session with its device block
    // replaced by the server's own denial table fed a non-store capability denial, so the block is what the server
    // would send if the rule ever produced one.
    "capability-false": () => {
      const subject = "session/device-denied-capability-false";
      const body = structuredClone(writesAvailable.body);
      // The person's own ack capability is the one the device block reports as false.
      jsonObject(jsonObject(body, subject).capabilities, subject).ack = false;
      jsonObject(body, subject).device = sessionDeviceFrom({
        authMode: "proxy-header",
        indexPresent: true,
        deviceId: writesAvailable.deviceId,
        identity: OPERATOR,
        capabilities: { flags: { ack: false, silence: true }, denials: { ack: { kind: "identity" }, silence: null } },
      });
      return Promise.resolve(body);
    },
  };

  const out = new Map<DeviceWriteDenial, unknown>();
  for (const denial of DEVICE_WRITE_DENIALS) {
    const subject = `session/device-denied-${denial}`;
    const produce = (producers as Partial<Record<string, () => Promise<unknown>>>)[denial];
    if (produce === undefined) throw new ContractToolError("SCENARIO_INVALID", subject, "no scenario produces this denial");
    const body = await produce();
    const device = assertSessionDevice(body, subject);
    if (device.denial !== denial) throw new ContractToolError("SCENARIO_INVALID", subject, `expected device.denial ${denial}`);
    out.set(denial, body);
  }
  return out;
}

/** Guard: a proxy-header server with active push advertises exactly `["live-activity","push","writes"]`. */
async function writesCapabilitiesSessionBody(): Promise<unknown> {
  const subject = "session/writes-capabilities";
  const body = await stubDeviceSession({}, () => ({}));
  const capabilities = jsonObject(jsonObject(body, subject).contract, subject).capabilities;
  const expected = [LIVE_ACTIVITY_CAPABILITY, PUSH_CAPABILITY, WRITES_CAPABILITY];
  if (JSON.stringify(capabilities) !== JSON.stringify(expected)) {
    throw new ContractToolError("SCENARIO_INVALID", subject, `expected contract.capabilities to be ${JSON.stringify(expected)}`);
  }
  if (Object.hasOwn(jsonObject(body, subject), "device")) {
    throw new ContractToolError("SCENARIO_INVALID", subject, "a session read without X-Pulse-Device carries no device member");
  }
  return body;
}

/** Guard: the push-capability call must advertise exactly `["push"]`. */
function assertPushCapability(body: unknown): void {
  const subject = "session/push-capability";
  const capabilities = jsonObject(jsonObject(body, subject).contract, subject).capabilities;
  if (JSON.stringify(capabilities) !== JSON.stringify([PUSH_CAPABILITY])) {
    throw new ContractToolError("SCENARIO_INVALID", subject, `expected contract.capabilities to be ["${PUSH_CAPABILITY}"]`);
  }
}

export const sessionScenarios: ScenarioModule = {
  group: "session",
  operation: "GET /api/session",
  async build() {
    const trusted = { authMode: "proxy-header", healthyWritePath: true } as const;
    const empty = await sessionBody();
    const typical = await sessionBody({ ...trusted, identity: OPERATOR });
    // Every optional member present (the device block) and every nullable member set (identity, device.denial).
    const allOptional = await degradedDeviceSessionBody();
    const maxSize = await sessionBody({ ...trusted, identity: LONGEST_IDENTITY });
    assertAllCapabilities(typical, "typical");
    assertAllCapabilities(maxSize, "max-size");

    const unknownCapability = structuredClone(typical);
    jsonObject(jsonObject(unknownCapability, "session/unknown-capability").contract, "session/unknown-capability").capabilities =
      ["future-capability"];

    // Every stub runtime below is closed before its helper returns, so no capability provider outlives it.
    const writesAvailable = await writesAvailableSessionBody();
    const denials = await deviceDenialBodies(writesAvailable, allOptional);
    const writesCapabilities = await writesCapabilitiesSessionBody();

    const pushCapability = await sessionBody({ pushCapability: true });
    assertPushCapability(pushCapability);

    return [
      jsonFixture(this, "empty", "response", 200, empty),
      jsonFixture(this, "typical", "response", 200, typical),
      jsonFixture(this, "all-optional", "response", 200, allOptional),
      jsonFixture(this, "max-size", "response", 200, maxSize),
      jsonFixture(this, "error-invalid-request", "error", 400, await errorEnvelopeBody("INVALID_REQUEST", 400)),
      jsonFixture(this, "unknown-capability", "response", 200, unknownCapability),
      jsonFixture(this, "push-capability", "response", 200, pushCapability),
      jsonFixture(this, "device-writes-available", "response", 200, writesAvailable.body),
      ...[...denials].map(([denial, body]) => jsonFixture(this, `device-denied-${denial}`, "response", 200, body)),
      jsonFixture(this, "writes-capabilities", "response", 200, writesCapabilities),
    ];
  },
};
