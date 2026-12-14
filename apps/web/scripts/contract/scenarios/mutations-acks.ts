// Acknowledge and remove-acknowledgement fixtures. Every body is a real mutation dispatcher answer from a stub
// write runtime, driven the way the phone drives it (trusted proxy identity plus the device credential).

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";

import { ContractToolError } from "../errors.js";
import type { StubWriteRuntime } from "../stub-context.js";
import type { ScenarioFixture } from "../types.js";
import { jsonFixture } from "./common.js";
import type { ScenarioModule } from "./index.js";
import { MUTATION_PATHS, mutationBody, typicalAckBody, typicalRemoveAckBody } from "./mutations-common.js";
import {
  refusalFixtures,
  replayedFixture,
  requestFixture,
  SETUP_IDEMPOTENCY_KEY,
  withWriteStub,
} from "./mutations-refusals.js";
import { FINGERPRINT } from "./push-common.js";

// The silence modules share these helpers through this module.
export { confirmRequest, withWriteStub } from "./mutations-refusals.js";

/** A note of exactly the code-point limit, ending in a two-byte character. */
export function maxNote(): string {
  return `${"a".repeat(CONTRACT_LIMITS.mutation.noteMaxChars - 1)}é`;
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

    fixtures.push(await requestFixture(this, "request-typical", typicalAckBody(), 200, null));
    fixtures.push(await requestFixture(this, "request-with-note", { ...typicalAckBody(), note: maxNote() }, 200, null));
    fixtures.push(
      await requestFixture(this, "request-reject-note-too-long", { ...typicalAckBody(), note: `a${maxNote()}` }, 200, "INVALID_REQUEST"),
    );
    fixtures.push(
      await requestFixture(this, "request-reject-unknown-member", { ...typicalAckBody(), expiresAt: "2026-01-01T01:00:00.000Z" }, 200, "INVALID_REQUEST"),
    );
    fixtures.push(
      await requestFixture(this, "request-reject-fingerprint-control", { fingerprint: `${FINGERPRINT(1)}\u0007` }, 200, "INVALID_REQUEST"),
    );

    const succeeded = await withWriteStub({}, async (stub) =>
      mutationBody(await stub.post(MUTATION_PATHS.ack, typicalAckBody()), 200, { outcome: "succeeded" }, subject("succeeded")),
    );
    fixtures.push(jsonFixture(this, "succeeded", "response", 200, succeeded));
    fixtures.push(await replayedFixture(this, typicalAckBody, 200));

    fixtures.push(
      ...(await refusalFixtures(this, "ack.set", {
        typical: typicalAckBody,
        badMember: { fingerprint: 42 },
        conflicting: () => ({ ...typicalAckBody(), note: "Example note" }),
      })),
    );

    const writeFailed = await withWriteStub({}, async (stub) => {
      stub.failAckPersist();
      return mutationBody(await stub.post(MUTATION_PATHS.ack, typicalAckBody()), 500, { reason: "write-failed" }, subject("failed-write-failed"));
    });
    fixtures.push(jsonFixture(this, "failed-write-failed", "error", 500, writeFailed));

    const notFiring = await withWriteStub({}, async (stub) =>
      mutationBody(
        await stub.post(MUTATION_PATHS.ack, { fingerprint: FINGERPRINT(99) }),
        404,
        { reason: "alert-not-firing" },
        subject("failed-alert-not-firing"),
      ),
    );
    fixtures.push(jsonFixture(this, "failed-alert-not-firing", "error", 404, notFiring));
    return fixtures;
  },
};

export const mutationsAckRemoveScenarios: ScenarioModule = {
  group: "mutations-ack-remove",
  operation: `POST ${MUTATION_PATHS.removeAck}`,
  async build() {
    const subject = (scenario: string): string => `${this.group}/${scenario}`;
    const fixtures: ScenarioFixture[] = [];

    fixtures.push(await requestFixture(this, "request-typical", typicalRemoveAckBody(), 200, null, acknowledgeFirst));
    fixtures.push(await requestFixture(this, "request-reject-missing-fingerprint", {}, 200, "INVALID_REQUEST"));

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
    fixtures.push(await replayedFixture(this, typicalRemoveAckBody, 200, acknowledgeFirst));

    fixtures.push(
      ...(await refusalFixtures(this, "ack.remove", {
        typical: typicalRemoveAckBody,
        badMember: { fingerprint: 42 },
        conflicting: () => ({ fingerprint: FINGERPRINT(2) }),
      })),
    );

    const writeFailed = await withWriteStub({}, async (stub) => {
      await acknowledgeFirst(stub);
      stub.failAckPersist();
      return mutationBody(
        await stub.post(MUTATION_PATHS.removeAck, typicalRemoveAckBody()),
        500,
        { reason: "write-failed" },
        subject("failed-write-failed"),
      );
    });
    fixtures.push(jsonFixture(this, "failed-write-failed", "error", 500, writeFailed));
    return fixtures;
  },
};
