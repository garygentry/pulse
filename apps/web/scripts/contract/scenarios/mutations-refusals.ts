// The refusal rows every phone-write group shares, plus the request-fixture and replay helpers. Every body is a real
// mutation dispatcher answer from a stub write runtime, checked by `mutationBody` against the status/code policy.

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import type { ApiErrorCode, MutationReason } from "@pulse/web-data/wire";

import { refusalResponse } from "../../../src/server/mutations/refusal.js";
import type { MutationAction } from "../../../src/server/mutations/registry.js";
import { ContractToolError } from "../errors.js";
import { createStubWriteRuntime, type StubWriteOptions, type StubWriteRuntime } from "../stub-context.js";
import type { ScenarioFixture } from "../types.js";
import { jsonFixture } from "./common.js";
import type { ScenarioModule } from "./index.js";
import { mutationBody, policyFor } from "./mutations-common.js";
import { verdictOf } from "./push-stub.js";

/** A syntactically valid credential that no server issued (the public-safe placeholder). */
export const UNKNOWN_CREDENTIAL = "A".repeat(43);
/** A second Idempotency-Key, for a setup write that must not collide with the fixture's own key. */
export const SETUP_IDEMPOTENCY_KEY = "B".repeat(32);

/** A setup step run on the stub before the fixture's own request. */
export type StubSetup = (stub: StubWriteRuntime) => Promise<void>;

/** Run `fn` against a fresh write runtime and always close it. */
export async function withWriteStub<T>(options: StubWriteOptions, fn: (stub: StubWriteRuntime) => Promise<T>): Promise<T> {
  const stub = await createStubWriteRuntime(options);
  try {
    return await fn(stub);
  } finally {
    await stub.close();
  }
}

/** The path of a mutation module's operation (`POST <path>`). */
export function pathOf(module: Pick<ScenarioModule, "operation">): string {
  return module.operation.replace(/^POST /, "");
}

/**
 * Send a request fixture through a fresh write runtime and check the server agrees: an accepted body succeeds with
 * `successStatus`, a rejected one is refused 400 `invalid-body`.
 *
 * @throws {ContractToolError} SCENARIO_INVALID when the server disagrees
 */
export async function confirmRequest(
  path: string,
  body: unknown,
  successStatus: 200 | 201,
  accepted: boolean,
  subject: string,
  setup?: StubSetup,
): Promise<void> {
  const status = await withWriteStub({}, async (stub) => {
    if (setup !== undefined) await setup(stub);
    const res = await stub.post(path, body);
    await res.body?.cancel();
    return res.status;
  });
  const expected = accepted ? successStatus : 400;
  if (status !== expected) {
    throw new ContractToolError("SCENARIO_INVALID", subject, `the server disagrees with the fixture (status ${status}, expected ${expected})`);
  }
}

/**
 * A `request` fixture confirmed by the server's verdict: `rejection` null means the body is accepted with
 * `successStatus`, otherwise it is refused 400 with that code.
 *
 * @throws {ContractToolError} SCENARIO_INVALID when the server disagrees
 */
export async function requestFixture(
  module: ScenarioModule,
  scenario: string,
  body: unknown,
  successStatus: 200 | 201,
  rejection: ApiErrorCode | null,
  setup?: StubSetup,
): Promise<ScenarioFixture> {
  const verdict = await withWriteStub({}, async (stub) => {
    if (setup !== undefined) await setup(stub);
    return verdictOf(await stub.post(pathOf(module), body), successStatus, rejection);
  });
  if (verdict !== null) throw new ContractToolError("SCENARIO_INVALID", `${module.group}/${scenario}`, `the server disagrees: ${verdict}`);
  return jsonFixture(module, scenario, "request", null, body, rejection === null ? {} : { expect: "reject", rejection });
}

/** The second answer to the same key and body, and the `Idempotency-Replayed` header it carried. */
export interface ReplayedAnswer {
  readonly body: unknown;
  readonly replayedHeader: string | null;
}

/**
 * Send `body` twice under the default key and return the second (replayed) answer.
 *
 * @throws {ContractToolError} SCENARIO_INVALID when either answer is not a success at `status`
 */
export async function replayedAnswer(
  path: string,
  body: () => unknown,
  status: 200 | 201,
  subject: string,
  setup?: StubSetup,
): Promise<ReplayedAnswer> {
  return withWriteStub({}, async (stub) => {
    if (setup !== undefined) await setup(stub);
    await mutationBody(await stub.post(path, body()), status, { outcome: "succeeded" }, subject);
    const second = await stub.post(path, body());
    const replayedHeader = second.headers.get("idempotency-replayed");
    return { body: await mutationBody(second, status, { outcome: "succeeded" }, subject), replayedHeader };
  });
}

/**
 * The `replayed` response fixture. The body carries no trace of the replay; the `Idempotency-Replayed: true` header
 * is checked here and pinned by the contract scenario tests.
 *
 * @throws {ContractToolError} SCENARIO_INVALID when the second answer is not marked replayed
 */
export async function replayedFixture(
  module: ScenarioModule,
  body: () => unknown,
  status: 200 | 201,
  setup?: StubSetup,
): Promise<ScenarioFixture> {
  const subject = `${module.group}/replayed`;
  const answer = await replayedAnswer(pathOf(module), body, status, subject, setup);
  if (answer.replayedHeader !== "true") throw new ContractToolError("SCENARIO_INVALID", subject, "the second answer is not replayed");
  return jsonFixture(module, "replayed", "response", status, answer.body);
}

/** The bodies one group's refusal rows send. */
export interface RefusalBodies {
  /** The typical body; a function so a time-bound body is fresh for each request. */
  readonly typical: () => unknown;
  /** The typical body with one member of the wrong type (`details.fields` names it). */
  readonly badMember: unknown;
  /** A different valid body, sent under the typical body's key for the idempotency conflict. */
  readonly conflicting: () => unknown;
}

/** The stub knob that degrades the store `action` writes through. */
function degradedFor(action: MutationAction): NonNullable<StubWriteOptions["degraded"]> {
  return action.startsWith("ack.") ? "acks" : "alertmanager";
}

/**
 * The refusal rows every phone-write group carries, each a real dispatcher answer:
 * untrusted identity, the device and same-origin refusals, capability, the write-path and audit degradations, the
 * body guards and the idempotency guards.
 *
 * @throws {ContractToolError} SCENARIO_INVALID when any answer disagrees with the mutation policy
 */
export async function refusalFixtures(
  module: ScenarioModule,
  action: MutationAction,
  body: RefusalBodies,
): Promise<ScenarioFixture[]> {
  const path = pathOf(module);
  const fixtures: ScenarioFixture[] = [];
  const row = async (
    scenario: string,
    reason: MutationReason,
    send: (stub: StubWriteRuntime) => Promise<Response>,
    options: StubWriteOptions = {},
  ): Promise<unknown> => {
    const status = policyFor(reason).status;
    const out = await withWriteStub(options, async (stub) => mutationBody(await send(stub), status, { reason }, `${module.group}/${scenario}`));
    fixtures.push(jsonFixture(module, scenario, "error", status, out));
    return out;
  };

  await row("refused-untrusted-identity", "untrusted-identity", (stub) => stub.post(path, body.typical(), { "remote-user": null }));
  await row("refused-device-unauthorized", "device-unauthorized", (stub) =>
    stub.post(path, body.typical(), { "x-pulse-device": UNKNOWN_CREDENTIAL }),
  );
  // Two X-Pulse-Device values arrive comma-joined; a repeated header is never a credential.
  await row("refused-device-repeated", "device-unauthorized", (stub) =>
    stub.post(path, body.typical(), { "x-pulse-device": `${stub.credential}, ${stub.credential}` }),
  );
  await row("refused-cross-origin", "cross-origin", (stub) => stub.post(path, body.typical(), { "sec-fetch-site": "cross-site" }));
  // The device header did not arrive: the request takes the browser path, whose same-origin check refuses it.
  await row("refused-cross-origin-header-dropped", "cross-origin", (stub) =>
    stub.post(path, body.typical(), { "x-pulse-device": null, authorization: `Bearer ${stub.credential}` }),
  );

  // capability-false is unreachable through the route: in proxy-header mode with a trusted identity the capability
  // gate emits only store denials (503 write-path-degraded), and the mode/identity denials are refused earlier as
  // untrusted-identity. The fixture is the dispatcher's own refusal builder for that reason, not a hand-built body.
  const capabilitySubject = `${module.group}/refused-capability-false`;
  const capability = await mutationBody(
    refusalResponse("capability-false", { action, requestId: crypto.randomUUID(), viaDevice: true }),
    policyFor("capability-false").status,
    { reason: "capability-false" },
    capabilitySubject,
  );
  fixtures.push(jsonFixture(module, "refused-capability-false", "error", policyFor("capability-false").status, capability));

  await row("refused-write-path-degraded", "write-path-degraded", (stub) => stub.post(path, body.typical()), {
    degraded: degradedFor(action),
  });
  const invalid = await row("refused-invalid-body", "invalid-body", (stub) => stub.post(path, "{"));
  assertFields(invalid, false, `${module.group}/refused-invalid-body`);
  const fields = await row("refused-invalid-body-fields", "invalid-body", (stub) => stub.post(path, body.badMember));
  assertFields(fields, true, `${module.group}/refused-invalid-body-fields`);
  await row("refused-missing-idempotency-key", "missing-idempotency-key", (stub) =>
    stub.post(path, body.typical(), { "idempotency-key": null }),
  );
  await row("refused-body-too-large", "body-too-large", (stub) => stub.post(path, oversizeBody(body.typical())));
  await row("refused-idempotency-conflict", "idempotency-conflict", async (stub) => {
    const first = await stub.post(path, body.typical());
    if (first.status >= 400) throw new ContractToolError("SCENARIO_INVALID", `${module.group}/refused-idempotency-conflict`, `first write answered ${first.status}`);
    await first.body?.cancel();
    return stub.post(path, body.conflicting());
  });
  await row("refused-audit-unavailable", "audit-unavailable", (stub) => stub.post(path, body.typical()), { auditFails: true });
  return fixtures;
}

/** `body` as JSON padded with trailing spaces to exactly one byte over the mutation body limit. */
function oversizeBody(body: unknown): string {
  const json = JSON.stringify(body);
  return json + " ".repeat(CONTRACT_LIMITS.mutation.bodyBytes + 1 - new TextEncoder().encode(json).length);
}

/** Check an invalid-body fixture carries `details.fields` exactly when `expected`. */
function assertFields(body: unknown, expected: boolean, subject: string): void {
  const details = (body as { details?: Record<string, unknown> }).details ?? {};
  if (Object.hasOwn(details, "fields") !== expected) {
    throw new ContractToolError("SCENARIO_INVALID", subject, `details.fields is ${expected ? "absent" : "present"}`);
  }
}

/**
 * The mutation reasons no fixture produces, each with why. Every other `MutationReason` has at least one fixture under
 * `contract/fixtures/mutations-*`; the contract scenario tests hold both halves.
 */
export const UNPRODUCED_REASONS: Readonly<Partial<Record<MutationReason, string>>> = Object.freeze({
  internal: "an encoder defect or a handler throw; no request reaches it without a code fault",
  "client-not-permitted": "applies only to proposal writes, which are not phone operations",
  "entity-not-found": "returned by proposal writes only",
  "stale-proposal": "returned by proposal writes only",
  "upstream-transport": "a network failure; the stub Alertmanager does not script it, and it shares the upstream-other row upstream-upstream-status proves",
  "upstream-malformed-json": "an unparseable Alertmanager answer; the stub Alertmanager does not script it, and it shares the upstream-other row upstream-upstream-status proves",
  "upstream-invalid-shape": "an Alertmanager answer of the wrong shape; the stub Alertmanager does not script it, and it shares the upstream-other row upstream-upstream-status proves",
  "upstream-incompatible": "an unsupported Alertmanager version; the stub Alertmanager does not script it, and it shares the upstream-other row upstream-upstream-status proves",
  "upstream-overflow": "an Alertmanager answer over the read bound; the stub Alertmanager does not script it, and it shares the upstream-other row upstream-upstream-status proves",
  "upstream-disabled": "a disabled Alertmanager client; the stub Alertmanager does not script it, and it shares the upstream-other row upstream-upstream-status proves",
});
