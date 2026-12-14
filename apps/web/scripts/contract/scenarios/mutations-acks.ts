// Acknowledge and remove-acknowledgement fixtures. Every body is a real mutation dispatcher answer from a stub
// write runtime, driven the way the phone drives it (trusted proxy identity plus the device credential).

import { MUTATION_PATHS, mutationBody, typicalAckBody, typicalRemoveAckBody } from "./mutations-common.js";
import { ContractToolError } from "../errors.js";
import { createStubWriteRuntime, type StubWriteOptions, type StubWriteRuntime } from "../stub-context.js";
import type { ScenarioFixture } from "../types.js";
import { jsonFixture } from "./common.js";
import type { ScenarioModule } from "./index.js";

/** A syntactically valid credential that no server issued. */
const UNKNOWN_CREDENTIAL = "A".repeat(43);
/** A second Idempotency-Key, for a setup write that must not collide with the fixture's own key. */
const SETUP_IDEMPOTENCY_KEY = "B".repeat(32);

/** Run `fn` against a fresh write runtime and always close it. */
export async function withWriteStub<T>(options: StubWriteOptions, fn: (stub: StubWriteRuntime) => Promise<T>): Promise<T> {
  const stub = await createStubWriteRuntime(options);
  try {
    return await fn(stub);
  } finally {
    await stub.close();
  }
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
  setup?: (stub: StubWriteRuntime) => Promise<void>,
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

/** Acknowledge FINGERPRINT(1) under a setup key, so a later remove finds an ack. */
async function acknowledgeFirst(stub: StubWriteRuntime): Promise<void> {
  const res = await stub.post(MUTATION_PATHS.ack, typicalAckBody(), { "idempotency-key": SETUP_IDEMPOTENCY_KEY });
  if (res.status !== 200) throw new ContractToolError("SCENARIO_INVALID", "mutations-ack-remove", `setup ack answered ${res.status}`);
  await res.body?.cancel();
}

export const mutationsAckScenarios: ScenarioModule = {
  group: "mutations-ack",
  operation: `POST ${MUTATION_PATHS.ack}`,
  async build() {
    const subject = (scenario: string): string => `${this.group}/${scenario}`;
    const fixtures: ScenarioFixture[] = [];

    await confirmRequest(MUTATION_PATHS.ack, typicalAckBody(), 200, true, subject("request-typical"));
    fixtures.push(jsonFixture(this, "request-typical", "request", null, typicalAckBody()));

    const succeeded = await withWriteStub({}, async (stub) =>
      mutationBody(await stub.post(MUTATION_PATHS.ack, typicalAckBody()), 200, { outcome: "succeeded" }, subject("succeeded")),
    );
    fixtures.push(jsonFixture(this, "succeeded", "response", 200, succeeded));

    const deviceUnauthorized = await withWriteStub({}, async (stub) =>
      mutationBody(
        await stub.post(MUTATION_PATHS.ack, typicalAckBody(), { "x-pulse-device": UNKNOWN_CREDENTIAL }),
        401,
        { reason: "device-unauthorized" },
        subject("refused-device-unauthorized"),
      ),
    );
    fixtures.push(jsonFixture(this, "refused-device-unauthorized", "error", 401, deviceUnauthorized));
    return fixtures;
  },
};

export const mutationsAckRemoveScenarios: ScenarioModule = {
  group: "mutations-ack-remove",
  operation: `POST ${MUTATION_PATHS.removeAck}`,
  async build() {
    const subject = (scenario: string): string => `${this.group}/${scenario}`;
    const fixtures: ScenarioFixture[] = [];

    await confirmRequest(MUTATION_PATHS.removeAck, typicalRemoveAckBody(), 200, true, subject("request-typical"));
    fixtures.push(jsonFixture(this, "request-typical", "request", null, typicalRemoveAckBody()));

    const succeeded = await withWriteStub({}, async (stub) => {
      await acknowledgeFirst(stub);
      return mutationBody(
        await stub.post(MUTATION_PATHS.removeAck, typicalRemoveAckBody()),
        200,
        { outcome: "succeeded" },
        subject("succeeded"),
      );
    });
    fixtures.push(jsonFixture(this, "succeeded", "response", 200, succeeded));
    return fixtures;
  },
};
