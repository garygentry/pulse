// Live Activity payload fixtures: the APNs body the follow sender builds, produced by the server's own pure
// content-state derivation and request builder from fixed inputs at the fixture epoch.

import type { ActiveAlert, LiveActivityPayload } from "@pulse/web-data/wire";

import { activityStateFor } from "../../../src/server/push/follows/differ.js";
import { buildLiveActivityRequest } from "../../../src/server/push/follows/sender.js";
import { ContractToolError } from "../errors.js";
import { at, atMs, jsonFixture, PLACEHOLDER } from "./common.js";
import type { ScenarioModule } from "./index.js";
import { FINGERPRINT } from "./push-common.js";

/** The stub app topic (public-safe). */
const TOPIC = "com.example.pulse";
/** Seconds after `timestamp` at which the content goes stale. */
const STALE_SECONDS = 900;

/** The fixture alert: FINGERPRINT(1), firing on host 1, no ack and no silence. */
function fixtureAlert(): ActiveAlert {
  return {
    fingerprint: FINGERPRINT(1),
    state: "firing",
    severity: "critical",
    name: "ExampleHostDown",
    target: { kind: "host", id: PLACEHOLDER.hostName(1) },
    startsAt: at(-600),
    labels: { alertname: "ExampleHostDown", host: PLACEHOLDER.hostName(1), severity: "critical" },
    annotations: {},
    receivers: [],
    silencedBy: [],
    inhibitedBy: [],
    group: null,
    historyRef: null,
  };
}

/** Build and decode one Live Activity body, or a SCENARIO_INVALID throw. */
function liveActivityBody(event: "update" | "end", subject: string): LiveActivityPayload {
  const built = buildLiveActivityRequest({
    topic: TOPIC,
    event,
    state: activityStateFor(fixtureAlert(), [], null),
    priority: "10",
    nowMs: atMs(0),
    endsAtMs: atMs(28_800),
  });
  if (!built.ok) throw new ContractToolError("SCENARIO_INVALID", subject, built.reason);
  return JSON.parse(new TextDecoder().decode(built.request.body)) as LiveActivityPayload;
}

/** Guard: the stale date, the dismissal date only on `end`, and whole-second timestamps. */
function assertLiveActivityPayload(body: LiveActivityPayload, subject: string): void {
  const aps = body.aps;
  const fail = (reason: string): never => {
    throw new ContractToolError("SCENARIO_INVALID", subject, reason);
  };
  if (!Number.isInteger(aps.timestamp) || !Number.isInteger(aps["stale-date"])) fail("a timestamp is not whole seconds");
  if (aps["stale-date"] !== aps.timestamp + STALE_SECONDS) fail("stale-date is not timestamp + 900");
  if ((aps.event === "end") !== (aps["dismissal-date"] !== undefined)) fail("dismissal-date must be present exactly on end");
}

export const pushLiveActivityScenarios: ScenarioModule = {
  group: "push-live-activity",
  operation: "push-live-activity",
  async build() {
    const subject = `${this.group}/update-firing`;
    const updateFiring = liveActivityBody("update", subject);
    assertLiveActivityPayload(updateFiring, subject);
    if (updateFiring.aps["content-state"].status !== "firing") {
      throw new ContractToolError("SCENARIO_INVALID", subject, "the content state is not firing");
    }
    return [jsonFixture(this, "update-firing", "payload", null, updateFiring)];
  },
};
