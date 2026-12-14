// Follow and unfollow fixtures: the Live Activity follow routes driven through a configured stub push runtime whose
// latest cycle has FINGERPRINT(1) firing.

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import type { CycleState } from "@pulse/web-data/cycle";
import type { ApiErrorCode, FollowBody, FollowResult } from "@pulse/web-data/wire";

import type { ServerRuntime } from "../../../src/server/refresh.js";
import { PUSH_PATHS } from "../../../src/server/push/constants.js";
import { ContractToolError } from "../errors.js";
import { responseBody, type StubPushRuntime } from "../stub-context.js";
import type { ScenarioFixture } from "../types.js";
import { at, jsonFixture, PLACEHOLDER } from "./common.js";
import type { ScenarioModule } from "./index.js";
import { APNS_TOKEN_PLACEHOLDER, FINGERPRINT } from "./push-common.js";
import { pushErrorBody, verdictOf, withStub } from "./push-stub.js";

/** The all-zero ActivityKit token (public-safe). */
export const ACTIVITY_TOKEN_PLACEHOLDER = "0".repeat(64);

/** The typical follow body: the all-zero token, started at the fixture epoch. */
export const TYPICAL_FOLLOW: FollowBody = { activityToken: ACTIVITY_TOKEN_PLACEHOLDER, startedAt: at(0) };

/** The follow path for `fingerprint`. */
export const followPath = (fingerprint: string): string => PUSH_PATHS.follows.replace(":fingerprint", fingerprint);

/** The latest cycle the stub follow routes read: one firing alert per fingerprint (default FINGERPRINT(1)). */
function followCycle(fingerprints: readonly string[]): CycleState {
  const observedAt = at(0);
  const source = (name: string) => ({ state: "current", source: name, lastGoodAt: observedAt, message: null });
  const alertFor = (fingerprint: string) => ({
    fingerprint,
    state: "firing",
    severity: "critical",
    name: "ExampleHostDown",
    target: { kind: "host", id: PLACEHOLDER.hostName(1) },
    startsAt: observedAt,
    labels: { alertname: "ExampleHostDown", host: PLACEHOLDER.hostName(1), service: "example-service", severity: "critical" },
    annotations: {},
    receivers: [],
    silencedBy: [],
    inhibitedBy: [],
    group: null,
    historyRef: null,
  });
  return {
    observation: { generation: "g-fixture", seq: 1, observedAt, appVersion: "fixture", sources: {} },
    overview: { value: { alerts: [] } },
    alerts: {
      value: {
        generatedAt: observedAt,
        alertmanager: source("alertmanager"),
        vmalert: source("vmalert"),
        alerts: fingerprints.map(alertFor),
        rules: [],
        silences: [],
      },
    },
  } as unknown as CycleState;
}

/** Attach a server runtime whose latest cycle has `fingerprints` firing. */
export function attachFollowCycle(stub: StubPushRuntime, fingerprints: readonly string[] = [FINGERPRINT(1)]): void {
  const cycle = followCycle(fingerprints);
  stub.runtime.attachRuntime({
    getContext: () => ({ cycle }),
    getStatus: () => ({ model: { loaded: true, formatVersion: 2, error: null } }),
  } as unknown as ServerRuntime);
}

/** PUT a follow for `fingerprint`, authorised by `credential` when given. */
export function putFollow(stub: StubPushRuntime, fingerprint: string, body: unknown, credential: string | null): Promise<Response> {
  return stub.send("PUT", followPath(fingerprint), {
    body,
    ...(credential !== null ? { headers: { authorization: `Bearer ${credential}` } } : {}),
  });
}

/**
 * Pair a device and register it (a follow needs the device's APNs environment), attach the follow cycle, and return
 * the credential.
 */
export async function pairRegistered(stub: StubPushRuntime, fingerprints: readonly string[] = [FINGERPRINT(1)]): Promise<string> {
  attachFollowCycle(stub, fingerprints);
  const { credential } = await stub.pair();
  const res = await stub.send("PUT", PUSH_PATHS.device, {
    body: { apnsToken: APNS_TOKEN_PLACEHOLDER, environment: "production", preferences: { critical: true, warning: true, info: true } },
    headers: { authorization: `Bearer ${credential}` },
  });
  await responseBody(res, 200);
  return credential;
}

/** Pair and register a device, then PUT `body` for FINGERPRINT(1). */
async function followPaired(stub: StubPushRuntime, body: unknown): Promise<Response> {
  return putFollow(stub, FINGERPRINT(1), body, await pairRegistered(stub));
}

/** Guard: a follow result names the followed fingerprint and ends at startedAt + the maximum lifetime. */
function assertFollowResult(body: unknown, subject: string): FollowResult {
  const expected = { fingerprint: FINGERPRINT(1), endsAt: at(28_800) };
  if (JSON.stringify(body) !== JSON.stringify(expected)) {
    throw new ContractToolError("SCENARIO_INVALID", subject, `expected ${JSON.stringify(expected)}`);
  }
  return body as FollowResult;
}

/** A syntactically valid credential that no server issued. */
const PLACEHOLDER_CREDENTIAL = "A".repeat(43);

/** Request rows: scenario, body, and the error code the server answers for a rejected body (null: accepted). */
export const FOLLOW_REQUEST_ROWS: readonly (readonly [scenario: string, body: unknown, rejection: "INVALID_REQUEST" | null])[] = [
  ["request-typical", TYPICAL_FOLLOW, null],
  // The server lowercases the token before checking it, so an uppercase token is accepted, not refused.
  ["request-token-uppercase", { ...TYPICAL_FOLLOW, activityToken: "A".repeat(64) }, null],
  ["request-reject-token-too-long", { ...TYPICAL_FOLLOW, activityToken: "0".repeat(201) }, "INVALID_REQUEST"],
  ["request-reject-started-at", { ...TYPICAL_FOLLOW, startedAt: "not-a-date" }, "INVALID_REQUEST"],
  ["request-reject-unknown-member", { ...TYPICAL_FOLLOW, extra: true }, "INVALID_REQUEST"],
];

export const pushFollowScenarios: ScenarioModule = {
  group: "push-follow",
  operation: `PUT ${PUSH_PATHS.follows}`,
  async build() {
    const fixtures: ScenarioFixture[] = [];
    const errorBody = (res: Response, status: number, code: ApiErrorCode, scenario: string) =>
      pushErrorBody(res, status, code, `${this.group}/${scenario}`);

    for (const [scenario, body, rejection] of FOLLOW_REQUEST_ROWS) {
      const disagreement = await withStub({}, async (stub) => verdictOf(await followPaired(stub, body), 200, rejection));
      if (disagreement !== null) {
        throw new ContractToolError("SCENARIO_INVALID", `${this.group}/${scenario}`, `the server disagrees with the fixture (${disagreement})`);
      }
      fixtures.push(jsonFixture(this, scenario, "request", null, body, rejection === null ? {} : { expect: "reject", rejection }));
    }

    const followed = await withStub({}, async (stub) =>
      assertFollowResult(await responseBody(await followPaired(stub, TYPICAL_FOLLOW), 200), `${this.group}/followed`),
    );

    // A repeated PUT for the same fingerprint replaces the follow and answers the same result.
    const refollowed = await withStub({}, async (stub) => {
      const credential = await pairRegistered(stub);
      await responseBody(await putFollow(stub, FINGERPRINT(1), TYPICAL_FOLLOW, credential), 200);
      const again = await putFollow(stub, FINGERPRINT(1), TYPICAL_FOLLOW, credential);
      return assertFollowResult(await responseBody(again, 200), `${this.group}/refollowed`);
    });

    // One more distinct fingerprint than a device may follow.
    const followLimit = await withStub({}, async (stub) => {
      const max = CONTRACT_LIMITS.liveActivity.maxFollowsPerDevice;
      const fingerprints = Array.from({ length: max + 1 }, (_, i) => FINGERPRINT(i + 1));
      const credential = await pairRegistered(stub, fingerprints);
      for (const fingerprint of fingerprints.slice(0, max)) {
        await responseBody(await putFollow(stub, fingerprint, TYPICAL_FOLLOW, credential), 200);
      }
      const res = await putFollow(stub, fingerprints[max]!, TYPICAL_FOLLOW, credential);
      return assertReason(await errorBody(res, 409, "INVALID_REQUEST", "follow-limit"), "follow-limit", `${this.group}/follow-limit`);
    });

    const notFound = await withStub({}, async (stub) => {
      const res = await putFollow(stub, FINGERPRINT(99), TYPICAL_FOLLOW, await pairRegistered(stub));
      return assertReason(await errorBody(res, 404, "API_NOT_FOUND", "alert-not-found"), "alert-not-found", `${this.group}/alert-not-found`);
    });

    const unauthorized = await withStub({}, async (stub) => {
      attachFollowCycle(stub);
      return errorBody(await putFollow(stub, FINGERPRINT(1), TYPICAL_FOLLOW, null), 401, "UNAUTHORIZED", "unauthorized");
    });

    const invalidRequest = await withStub({}, async (stub) =>
      errorBody(await followPaired(stub, "{"), 400, "INVALID_REQUEST", "invalid-request"),
    );

    const tooLarge = await withStub({}, async (stub) => {
      const body = JSON.stringify("a".repeat(CONTRACT_LIMITS.request.bodyBytes - 1)); // bodyBytes + 1 bytes
      return errorBody(await followPaired(stub, body), 413, "PAYLOAD_TOO_LARGE", "payload-too-large");
    });

    const unavailable = await withStub({ state: "misconfigured" }, async (stub) =>
      errorBody(await putFollow(stub, FINGERPRINT(1), TYPICAL_FOLLOW, PLACEHOLDER_CREDENTIAL), 503, "PUSH_UNAVAILABLE", "push-unavailable"),
    );

    fixtures.push(
      jsonFixture(this, "followed", "response", 200, followed),
      jsonFixture(this, "refollowed", "response", 200, refollowed),
      jsonFixture(this, "follow-limit", "error", 409, followLimit),
      jsonFixture(this, "alert-not-found", "error", 404, notFound),
      jsonFixture(this, "unauthorized", "error", 401, unauthorized),
      jsonFixture(this, "invalid-request", "error", 400, invalidRequest),
      jsonFixture(this, "payload-too-large", "error", 413, tooLarge),
      jsonFixture(this, "push-unavailable", "error", 503, unavailable),
    );
    return fixtures;
  },
};

/** Guard: an error body's `details` is exactly `{reason}`. */
function assertReason(body: unknown, reason: string, subject: string): unknown {
  const details = (body as { details?: unknown }).details;
  if (JSON.stringify(details) !== JSON.stringify({ reason })) {
    throw new ContractToolError("SCENARIO_INVALID", subject, `expected details {"reason":"${reason}"}`);
  }
  return body;
}

export const pushUnfollowScenarios: ScenarioModule = {
  group: "push-unfollow",
  operation: `DELETE ${PUSH_PATHS.follows}`,
  async build() {
    const unauthorized = await withStub({}, async (stub) =>
      pushErrorBody(await stub.send("DELETE", followPath(FINGERPRINT(1))), 401, "UNAUTHORIZED", `${this.group}/unauthorized`),
    );
    return [jsonFixture(this, "unauthorized", "error", 401, unauthorized)];
  },
};
