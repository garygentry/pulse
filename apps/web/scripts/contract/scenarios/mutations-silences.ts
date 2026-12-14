// Create-silence and expire-silence fixtures. Every body is a real mutation dispatcher answer from a stub write
// runtime with a scripted Alertmanager.

import type { CreateSilenceBody } from "@pulse/web-data/wire";

import { ContractToolError } from "../errors.js";
import type { ScenarioFixture } from "../types.js";
import { at, jsonFixture } from "./common.js";
import type { ScenarioModule } from "./index.js";
import { confirmRequest, withWriteStub } from "./mutations-acks.js";
import { MUTATION_PATHS, mutationBody, typicalExpireBody, typicalSilenceBody } from "./mutations-common.js";

/** One hour from the server's wall clock: the server checks `endsAt` against now, not the fixture epoch. */
function liveEndsAt(): string {
  return new Date(Date.now() + 3_600_000).toISOString();
}

/** A live copy of a create body, so the server accepts it today. */
function live(body: CreateSilenceBody): CreateSilenceBody {
  return { ...body, endsAt: liveEndsAt() };
}

function isObject(value: unknown): value is Record<string, unknown> {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

/** Replace the effective `result.endsAt` (taken from the live request) with the fixture body's `endsAt`. */
function fixedEndsAt(body: unknown, endsAt: string, subject: string): unknown {
  if (!isObject(body) || !isObject(body["result"]) || typeof body["result"]["endsAt"] !== "string") {
    throw new ContractToolError("SCENARIO_INVALID", subject, "the create result carries no endsAt");
  }
  if (Number.isNaN(Date.parse(body["result"]["endsAt"]))) {
    throw new ContractToolError("SCENARIO_INVALID", subject, "result.endsAt is not an instant");
  }
  return { ...body, result: { ...body["result"], endsAt } };
}

export const mutationsSilenceScenarios: ScenarioModule = {
  group: "mutations-silence",
  operation: `POST ${MUTATION_PATHS.silence}`,
  async build() {
    const subject = (scenario: string): string => `${this.group}/${scenario}`;
    const fixtures: ScenarioFixture[] = [];

    const typical = typicalSilenceBody();
    await confirmRequest(MUTATION_PATHS.silence, live(typical), 201, true, subject("request-typical"));
    fixtures.push(jsonFixture(this, "request-typical", "request", null, typical));

    const succeeded = await withWriteStub({}, async (stub) =>
      mutationBody(await stub.post(MUTATION_PATHS.silence, live(typical)), 201, { outcome: "succeeded" }, subject("succeeded")),
    );
    fixtures.push(jsonFixture(this, "succeeded", "response", 201, fixedEndsAt(succeeded, at(3600), subject("succeeded"))));
    return fixtures;
  },
};

export const mutationsSilenceExpireScenarios: ScenarioModule = {
  group: "mutations-silence-expire",
  operation: `POST ${MUTATION_PATHS.expireSilence}`,
  async build() {
    const subject = (scenario: string): string => `${this.group}/${scenario}`;
    const fixtures: ScenarioFixture[] = [];

    await confirmRequest(MUTATION_PATHS.expireSilence, typicalExpireBody(), 200, true, subject("request-typical"));
    fixtures.push(jsonFixture(this, "request-typical", "request", null, typicalExpireBody()));

    const succeeded = await withWriteStub({}, async (stub) =>
      mutationBody(
        await stub.post(MUTATION_PATHS.expireSilence, typicalExpireBody()),
        200,
        { outcome: "succeeded" },
        subject("succeeded"),
      ),
    );
    fixtures.push(jsonFixture(this, "succeeded", "response", 200, succeeded));
    return fixtures;
  },
};
