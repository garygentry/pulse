// Follow and unfollow fixtures: the Live Activity follow routes driven through a configured stub push runtime whose
// latest cycle has FINGERPRINT(1) firing.

import type { CycleState } from "@pulse/web-data/cycle";
import type { FollowBody, FollowResult } from "@pulse/web-data/wire";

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
export async function pairRegistered(stub: StubPushRuntime): Promise<string> {
  attachFollowCycle(stub);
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

export const pushFollowScenarios: ScenarioModule = {
  group: "push-follow",
  operation: `PUT ${PUSH_PATHS.follows}`,
  async build() {
    const fixtures: ScenarioFixture[] = [];
    const disagreement = await withStub({}, async (stub) => verdictOf(await followPaired(stub, TYPICAL_FOLLOW), 200, null));
    if (disagreement !== null) {
      throw new ContractToolError("SCENARIO_INVALID", `${this.group}/request-typical`, `the server disagrees with the fixture (${disagreement})`);
    }
    fixtures.push(jsonFixture(this, "request-typical", "request", null, TYPICAL_FOLLOW));

    const followed = await withStub({}, async (stub) =>
      assertFollowResult(await responseBody(await followPaired(stub, TYPICAL_FOLLOW), 200), `${this.group}/followed`),
    );
    fixtures.push(jsonFixture(this, "followed", "response", 200, followed));
    return fixtures;
  },
};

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
