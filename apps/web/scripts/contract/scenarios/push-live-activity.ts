// Live Activity payload fixtures: the APNs body the follow sender builds, produced by the server's own pure
// content-state derivation and request builder from fixed inputs at the fixture epoch.

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import type { ActiveAlert, ActiveSilence, AlertActivityState, LiveActivityPayload } from "@pulse/web-data/wire";

import { activityStateFor, resolvedStateFrom } from "../../../src/server/push/follows/differ.js";
import { buildLiveActivityRequest } from "../../../src/server/push/follows/sender.js";
import { ContractToolError } from "../errors.js";
import type { ScenarioFixture } from "../types.js";
import { at, atMs, jsonFixture, jsonObject, PLACEHOLDER, utf8OfBytes } from "./common.js";
import type { ScenarioModule } from "./index.js";
import { FINGERPRINT } from "./push-common.js";

/** Why an `end` is sent. */
type EndReason = "resolved" | "lifetime";

/** The stub app topic (public-safe). */
const TOPIC = "com.example.pulse";
/** Seconds after `timestamp` at which the content goes stale. */
const STALE_SECONDS = 900;
/** Seconds after `timestamp` at which an ended activity is dismissed. */
const DISMISS_SECONDS = 900;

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

/** The silence that covers the fixture alert in `update-silenced`. */
const FIXTURE_SILENCE: ActiveSilence = {
  id: "00000000-0000-4000-8000-000000000001",
  matchers: [{ name: "alertname", value: "ExampleHostDown", isRegex: false, isEqual: true }],
  createdBy: "Example Operator",
  comment: "Example maintenance",
  startsAt: at(-60),
  endsAt: at(3_600),
  state: "active",
};

/** The fixture alert acknowledged by the example operator. */
function acknowledgedAlert(): ActiveAlert {
  return { ...fixtureAlert(), ack: { by: "Example Operator", at: at(-300), note: null } };
}

/** The content-state the server derives for `alert`, given the cycle's `silences`. */
function stateOf(alert: ActiveAlert, silences: readonly ActiveSilence[] = []): AlertActivityState {
  return activityStateFor(alert, silences, null);
}

/** Build and decode one Live Activity body, or a SCENARIO_INVALID throw. */
function liveActivityBody(
  event: "update" | "end",
  state: AlertActivityState,
  subject: string,
  endReason?: EndReason,
): LiveActivityPayload {
  const built = buildLiveActivityRequest({
    topic: TOPIC,
    event,
    state,
    priority: "10",
    nowMs: atMs(0),
    endsAtMs: atMs(28_800),
    ...(endReason !== undefined ? { endReason } : {}),
  });
  if (!built.ok) throw new ContractToolError("SCENARIO_INVALID", subject, built.reason);
  if (JSON.stringify(built.sentState) !== JSON.stringify(state)) {
    throw new ContractToolError("SCENARIO_INVALID", subject, "the builder bounded the content state");
  }
  return JSON.parse(new TextDecoder().decode(built.request.body)) as LiveActivityPayload;
}

/** Every string in a JSON value, depth first. */
function* strings(value: unknown): Generator<string> {
  if (typeof value === "string") yield value;
  else if (Array.isArray(value)) for (const item of value) yield* strings(item);
  else if (typeof value === "object" && value !== null) for (const item of Object.values(value)) yield* strings(item);
}

const TOKEN_LIKE = /^[0-9a-fA-F]{64,200}$/;

/**
 * Guard: the stale date (at once only on an `end`), the dismissal date only on `end`, whole-second timestamps, the serialised size within the
 * Live Activity payload limit, and no token-like value other than the all-zero placeholder.
 */
export function assertLiveActivityPayload(body: LiveActivityPayload, subject: string): void {
  const aps = body.aps;
  const fail = (reason: string): never => {
    throw new ContractToolError("SCENARIO_INVALID", subject, reason);
  };
  if (!Number.isInteger(aps.timestamp) || !Number.isInteger(aps["stale-date"])) fail("a timestamp is not whole seconds");
  const staleAtOnce = aps.event === "end" && aps["stale-date"] === aps.timestamp;
  if (!staleAtOnce && aps["stale-date"] !== aps.timestamp + STALE_SECONDS) fail("stale-date is not timestamp + 900");
  if ((aps.event === "end") !== (aps["dismissal-date"] !== undefined)) fail("dismissal-date must be present exactly on end");
  if (aps.event === "end" && aps["dismissal-date"] !== aps.timestamp + DISMISS_SECONDS) {
    fail("dismissal-date is not timestamp + 900");
  }
  const bytes = new TextEncoder().encode(JSON.stringify(body)).length;
  if (bytes > CONTRACT_LIMITS.liveActivity.payloadBytes) {
    fail(`the payload is ${bytes} bytes, over ${CONTRACT_LIMITS.liveActivity.payloadBytes}`);
  }
  for (const text of strings(body)) {
    if (TOKEN_LIKE.test(text) && !/^0+$/.test(text)) fail("an activity token is not the all-zero placeholder");
  }
}

export const pushLiveActivityScenarios: ScenarioModule = {
  group: "push-live-activity",
  operation: "push-live-activity",
  async build() {
    const firing = stateOf(fixtureAlert());
    const rows: readonly (readonly [scenario: string, event: "update" | "end", state: AlertActivityState, status: AlertActivityState["status"], endReason?: EndReason])[] = [
      ["update-firing", "update", firing, "firing"],
      ["update-acknowledged", "update", stateOf(acknowledgedAlert()), "acknowledged"],
      ["update-silenced", "update", stateOf({ ...fixtureAlert(), state: "silenced", silencedBy: [FIXTURE_SILENCE.id] }, [FIXTURE_SILENCE]), "silenced"],
      // The alert left a current, untrimmed list: the last state sent, marked resolved at the observation time.
      ["end-resolved", "end", resolvedStateFrom(firing, at(0))!, "resolved", "resolved"],
      // The follow's lifetime passed while the alert was still present: stale at once.
      ["end-lifetime", "end", firing, "firing", "lifetime"],
      // A 300-byte name on the longest target kind and id the wire allows, still under the payload limit unbounded.
      [
        "max-size",
        "update",
        stateOf({
          ...acknowledgedAlert(),
          name: utf8OfBytes(300),
          target: { kind: "endpoint", id: utf8OfBytes(CONTRACT_LIMITS.overview.textBytes) },
        }),
        "acknowledged",
      ],
    ];

    const fixtures: ScenarioFixture[] = [];
    let firingBody: LiveActivityPayload | null = null;
    for (const [scenario, event, state, status, endReason] of rows) {
      const subject = `${this.group}/${scenario}`;
      const body = liveActivityBody(event, state, subject, endReason);
      assertLiveActivityPayload(body, subject);
      if (body.aps["content-state"].status !== status) {
        throw new ContractToolError("SCENARIO_INVALID", subject, `the content state is not ${status}`);
      }
      if (scenario === "update-firing") firingBody = body;
      fixtures.push(jsonFixture(this, scenario, "payload", null, body));
    }

    // Forward compatibility: unknown members at the top level, in aps and in the content state.
    const subject = `${this.group}/unknown-field`;
    const unknownField = jsonObject(structuredClone(firingBody), subject);
    const aps = jsonObject(unknownField.aps, subject);
    aps["future-field"] = "1";
    jsonObject(aps["content-state"], subject)["futureField"] = "1";
    unknownField["future-field"] = "1";
    assertLiveActivityPayload(unknownField as unknown as LiveActivityPayload, subject);
    fixtures.push(jsonFixture(this, "unknown-field", "payload", null, unknownField));
    return fixtures;
  },
};
