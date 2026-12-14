// Create-silence and expire-silence fixtures. Every body is a real mutation dispatcher answer from a stub write
// runtime with a scripted Alertmanager.

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import type { ApiErrorCode, CreateSilenceBody, MutationReason, SilenceMatcherInput } from "@pulse/web-data/wire";

import { ContractToolError } from "../errors.js";
import type { StubWriteOptions } from "../stub-context.js";
import type { ScenarioFixture } from "../types.js";
import { at, jsonFixture } from "./common.js";
import type { ScenarioModule } from "./index.js";
import {
  MUTATION_PATHS,
  mutationBody,
  policyFor,
  TYPICAL_RATIONALE,
  typicalExpireBody,
  typicalSilenceBody,
} from "./mutations-common.js";
import { pathOf, refusalFixtures, replayedAnswer, replayedFixture, requestFixture, withWriteStub } from "./mutations-refusals.js";
import { verdictOf } from "./push-stub.js";

/** An instant `offsetSeconds` from some origin: the fixed epoch (`at`) or the server's wall clock (`liveAt`). */
type Instant = (offsetSeconds: number) => string;

/** An instant relative to now: the server checks `endsAt` against its wall clock, not the fixture epoch. */
const liveAt: Instant = (offsetSeconds) => new Date(Date.now() + offsetSeconds * 1000).toISOString();

/** A live copy of a create body, so the server accepts it today. */
function live(body: CreateSilenceBody, endsAt: string = liveAt(3600)): CreateSilenceBody {
  return { ...body, endsAt };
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

const MUTATION = CONTRACT_LIMITS.mutation;

/** The typical scope plus `label_NN` matchers up to `count` in total. */
function matchers(count: number): SilenceMatcherInput[] {
  const scope = [...typicalSilenceBody().matchers];
  for (let i = scope.length + 1; i <= count; i += 1) {
    scope.push({ name: `label_${String(i).padStart(2, "0")}`, value: "example-value" });
  }
  return scope;
}

/** A rationale of `rationaleMaxChars` code points that is `bytes` UTF-8 bytes long (ASCII plus two-byte "é"). */
function maxRationale(bytes: number): string {
  const wide = bytes - MUTATION.rationaleMaxChars;
  return "a".repeat(MUTATION.rationaleMaxChars - wide) + "é".repeat(wide);
}

/** UTF-8 bytes a rationale may take: the prefixed comment is bounded, so the text gets what the prefix leaves. */
const RATIONALE_MAX_BYTES = MUTATION.silenceCommentMaxBytes - new TextEncoder().encode(MUTATION.silenceCommentPrefix).length;
/** A rationale one code point short of the create minimum. */
const SHORT_RATIONALE = TYPICAL_RATIONALE.slice(0, MUTATION.rationaleMinChars - 1);

/**
 * A create-silence `request` fixture. The server is sent the body built on its wall clock; the fixture keeps the
 * same body built on the fixed epoch.
 *
 * @throws {ContractToolError} SCENARIO_INVALID when the server disagrees
 */
async function silenceRequest(
  module: ScenarioModule,
  scenario: string,
  make: (when: Instant) => unknown,
  rejection: ApiErrorCode | null,
): Promise<ScenarioFixture> {
  const verdict = await withWriteStub({}, async (stub) => verdictOf(await stub.post(pathOf(module), make(liveAt)), 201, rejection));
  if (verdict !== null) throw new ContractToolError("SCENARIO_INVALID", `${module.group}/${scenario}`, `the server disagrees: ${verdict}`);
  return jsonFixture(module, scenario, "request", null, make(at), rejection === null ? {} : { expect: "reject", rejection });
}

/** A failed (post-handler) response fixture from a scripted Alertmanager. */
async function failedFixture(
  module: ScenarioModule,
  scenario: string,
  reason: MutationReason,
  alertmanager: NonNullable<StubWriteOptions["alertmanager"]>,
  body: () => unknown,
): Promise<ScenarioFixture> {
  const status = policyFor(reason).status;
  const out = await withWriteStub({ alertmanager }, async (stub) =>
    mutationBody(await stub.post(pathOf(module), body()), status, { reason }, `${module.group}/${scenario}`),
  );
  return jsonFixture(module, scenario, "error", status, out);
}

/** The two upstream failures every silence operation carries: a timeout and a non-2xx Alertmanager answer. */
async function upstreamFixtures(module: ScenarioModule, body: () => unknown): Promise<ScenarioFixture[]> {
  return [
    await failedFixture(module, "failed-upstream-timeout", "upstream-timeout", "timeout", body),
    await failedFixture(module, "failed-upstream-upstream-status", "upstream-upstream-status", "status-500", body),
  ];
}

export const mutationsSilenceScenarios: ScenarioModule = {
  group: "mutations-silence",
  operation: `POST ${MUTATION_PATHS.silence}`,
  async build() {
    const subject = (scenario: string): string => `${this.group}/${scenario}`;
    const typical = typicalSilenceBody();
    const body = (when: Instant, patch: Record<string, unknown> = {}): unknown => ({ ...typicalSilenceBody(when(3600)), ...patch });
    const fixtures: ScenarioFixture[] = [];
    const request = async (scenario: string, make: (when: Instant) => unknown, rejection: ApiErrorCode | null = null): Promise<void> => {
      fixtures.push(await silenceRequest(this, scenario, make, rejection));
    };

    await request("request-typical", (when) => body(when));
    await request("request-max-matchers", (when) => body(when, { matchers: matchers(MUTATION.matchersMax) }));
    await request("request-max-rationale", (when) => body(when, { rationale: maxRationale(RATIONALE_MAX_BYTES) }));

    await request("request-reject-no-alertname", (when) => body(when, { matchers: typical.matchers.slice(1) }), "INVALID_REQUEST");
    await request("request-reject-too-many-matchers", (when) => body(when, { matchers: matchers(MUTATION.matchersMax + 1) }), "INVALID_REQUEST");
    await request(
      "request-reject-label-name",
      (when) => body(when, { matchers: [...typical.matchers, { name: "example-label", value: "example-value" }] }),
      "INVALID_REQUEST",
    );
    await request("request-reject-rationale-short", (when) => body(when, { rationale: SHORT_RATIONALE }), "INVALID_REQUEST");
    await request("request-reject-rationale-bytes", (when) => body(when, { rationale: maxRationale(RATIONALE_MAX_BYTES + 1) }), "INVALID_REQUEST");
    await request("request-reject-ends-past", (when) => body(when, { endsAt: when(-60) }), "INVALID_REQUEST");
    await request(
      "request-reject-ends-too-far",
      (when) => body(when, { endsAt: when(MUTATION.silenceMaxDurationMs / 1000 + 1) }),
      "INVALID_REQUEST",
    );
    await request(
      "request-reject-regex-member",
      (when) => body(when, { matchers: typical.matchers.map((m, i) => (i === 0 ? { ...m, isRegex: true } : m)) }),
      "INVALID_REQUEST",
    );

    const succeeded = await withWriteStub({}, async (stub) =>
      mutationBody(await stub.post(MUTATION_PATHS.silence, live(typical)), 201, { outcome: "succeeded" }, subject("succeeded")),
    );
    fixtures.push(jsonFixture(this, "succeeded", "response", 201, fixedEndsAt(succeeded, at(3600), subject("succeeded"))));

    // A replay must repeat the body byte for byte, so both sends share one live endsAt.
    const replayEndsAt = liveAt(3600);
    const replayed = await replayedAnswer(MUTATION_PATHS.silence, () => live(typical, replayEndsAt), 201, subject("replayed"));
    if (replayed.replayedHeader !== "true") throw new ContractToolError("SCENARIO_INVALID", subject("replayed"), "the second answer is not replayed");
    fixtures.push(jsonFixture(this, "replayed", "response", 201, fixedEndsAt(replayed.body, at(3600), subject("replayed"))));

    fixtures.push(
      ...(await refusalFixtures(this, "silence.create", {
        typical: () => live(typical),
        badMember: { ...live(typical), matchers: "alertname" },
        conflicting: () => ({ ...live(typical), rationale: "Example rationale" }),
      })),
    );
    fixtures.push(...(await upstreamFixtures(this, () => live(typical))));
    return fixtures;
  },
};

export const mutationsSilenceExpireScenarios: ScenarioModule = {
  group: "mutations-silence-expire",
  operation: `POST ${MUTATION_PATHS.expireSilence}`,
  async build() {
    const subject = (scenario: string): string => `${this.group}/${scenario}`;
    const fixtures: ScenarioFixture[] = [];

    fixtures.push(await requestFixture(this, "request-typical", typicalExpireBody(), 200, null));
    fixtures.push(await requestFixture(this, "request-with-rationale", { ...typicalExpireBody(), rationale: "Example rationale" }, 200, null));
    // The expire rationale is optional and has no minimum: a create-short rationale is accepted here.
    fixtures.push(await requestFixture(this, "request-rationale-short", { ...typicalExpireBody(), rationale: SHORT_RATIONALE }, 200, null));
    fixtures.push(
      await requestFixture(
        this,
        "request-reject-rationale-bytes",
        { ...typicalExpireBody(), rationale: maxRationale(RATIONALE_MAX_BYTES + 1) },
        200,
        "INVALID_REQUEST",
      ),
    );

    const succeeded = await withWriteStub({}, async (stub) =>
      mutationBody(
        await stub.post(MUTATION_PATHS.expireSilence, typicalExpireBody()),
        200,
        { outcome: "succeeded" },
        subject("succeeded"),
      ),
    );
    fixtures.push(jsonFixture(this, "succeeded", "response", 200, succeeded));
    fixtures.push(await replayedFixture(this, typicalExpireBody, 200));

    fixtures.push(
      ...(await refusalFixtures(this, "silence.expire", {
        typical: typicalExpireBody,
        badMember: { silenceId: 42 },
        conflicting: () => ({ ...typicalExpireBody(), rationale: "Example rationale" }),
      })),
    );
    fixtures.push(await failedFixture(this, "failed-silence-gone", "silence-gone", "silence-missing", typicalExpireBody));
    fixtures.push(...(await upstreamFixtures(this, typicalExpireBody)));
    return fixtures;
  },
};
