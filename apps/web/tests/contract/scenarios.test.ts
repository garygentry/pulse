// apps/web/tests/contract/scenarios.test.ts — the view, history and event fixture groups: the scenario set
// each group carries, max-size fixtures sitting exactly at their caps, the raw event transcripts and the
// derived unknown-enum fixtures.
//
// Generation is memoised per process; every case here shares the one `frozen: "report"` generation.

import { describe, expect, test } from "bun:test";
import { readdirSync } from "node:fs";
import { tmpdir } from "node:os";

import { CONTRACT_LIMITS, DEVICE_ID_PATTERN, ENUM_FALLBACKS } from "@pulse/web-data/contract";
import { DEVICE_WRITE_DENIALS, MUTATION_REASONS, SSE_RETRY_MS } from "@pulse/web-data/wire";

import { GENERATION } from "../../scripts/contract/scenarios/common.js";
import {
  MUTATION_PATHS,
  mutationBody,
  policyFor,
  typicalAckBody,
  typicalSilenceBody,
} from "../../scripts/contract/scenarios/mutations-common.js";
import { replayedAnswer, UNPRODUCED_REASONS } from "../../scripts/contract/scenarios/mutations-refusals.js";
import {
  createStubWriteRuntime,
  FIXTURE_IDEMPOTENCY_KEY,
  FIXTURE_REQUEST_ID,
  FIXTURE_SILENCE_ID,
  FIXTURE_TRUSTED_CIDR,
  FIXTURE_TRUSTED_PEER,
  type StubWriteRuntime,
} from "../../scripts/contract/stub-context.js";
import { currentSessionDevice } from "../../src/server/push/device-provider.js";
import { HISTORY_STATUS } from "../../src/server/routes/history.js";
import { fixtureIndex, generated, GENERATION_TIMEOUT } from "./generated.js";

const DECODER = new TextDecoder();
const ENCODER = new TextEncoder();
const FIXTURES = "contract/fixtures/";

async function bytesOf(path: string): Promise<Uint8Array> {
  const file = (await generated()).find((candidate) => candidate.path === FIXTURES + path);
  if (file === undefined) throw new Error(`not generated: ${path}`);
  return file.bytes;
}

// Fixture bodies are read structurally; the assertions below pin the members they touch.
// biome-ignore lint/suspicious/noExplicitAny: decoded JSON under test
async function json(path: string): Promise<any> {
  return JSON.parse(DECODER.decode(await bytesOf(`${path}.json`)));
}

async function text(path: string): Promise<string> {
  return DECODER.decode(await bytesOf(path));
}

async function scenariosOf(group: string): Promise<string[]> {
  const prefix = `${FIXTURES}${group}/`;
  return (await generated())
    .filter((file) => file.path.startsWith(prefix))
    .map((file) => file.path.slice(prefix.length))
    .filter((name) => !name.startsWith("unknown-enum-"))
    .sort();
}

const utf8Bytes = (value: string): number => ENCODER.encode(value).length;

const VIEW_SCENARIOS = [
  "all-optional.json", "bundle-error.json", "empty.json", "error-invalid-request.json", "error-not-ready.json",
  "max-size.json", "typical.json",
];
const HISTORY_ERRORS = Object.keys(HISTORY_STATUS).map((code) => `error-${code.toLowerCase().replaceAll("_", "-")}.json`);
const historyScenarios = (maxSize: readonly string[]): string[] =>
  ["all-optional.json", "bundle-error.json", "empty.json", "typical.json", ...HISTORY_ERRORS, ...maxSize].sort();

describe("scenario sets", () => {
  test("each current view carries the seven shared scenarios; overview adds unknown-fields", async () => {
    expect(await scenariosOf("overview")).toEqual([...VIEW_SCENARIOS, "unknown-fields.json"].sort());
    for (const group of ["alerts", "estate", "timeline"]) expect(await scenariosOf(group)).toEqual(VIEW_SCENARIOS);
  }, GENERATION_TIMEOUT);

  test("each history group carries the response scenarios, its max-size split and every mapped error", async () => {
    expect(HISTORY_ERRORS).toHaveLength(11);
    const points = ["max-size-points.json", "max-size-series.json"];
    expect(await scenariosOf("history-estate")).toEqual(historyScenarios(points));
    expect(await scenariosOf("history-target")).toEqual(historyScenarios(points));
    expect(await scenariosOf("history-alerts")).toEqual(historyScenarios(["max-size-intervals.json", "max-size-lanes.json"]));
    expect(await scenariosOf("history-checks")).toEqual(historyScenarios(["max-size.json"]));
  }, GENERATION_TIMEOUT);

  test("the events group carries tick bodies and raw transcripts", async () => {
    expect(await scenariosOf("events")).toEqual([
      "stream-resume-match.sse", "stream-typical.sse", "stream-unknown-event.sse",
      "tick-typical.json", "tick-unknown-fields.json", "tick-unknown-view.json",
    ]);
  }, GENERATION_TIMEOUT);

  test("history error fixtures carry the route's status for their code", async () => {
    const index = await fixtureIndex();
    for (const group of ["history-estate", "history-target", "history-alerts", "history-checks"]) {
      for (const [code, status] of Object.entries(HISTORY_STATUS)) {
        const scenario = `error-${code.toLowerCase().replaceAll("_", "-")}`;
        const entry = index.fixtures.find((candidate) => candidate.group === group && candidate.scenario === scenario);
        expect(entry).toMatchObject({ kind: "error", status, expect: "accept", webValidator: null });
        expect((await json(`${group}/${scenario}`)).code).toBe(code);
      }
    }
  }, GENERATION_TIMEOUT);

  test("not-ready and bundle-error bodies are the documented errors", async () => {
    for (const group of ["overview", "alerts", "estate", "timeline"]) {
      expect((await json(`${group}/error-not-ready`)).code).toBe("NOT_READY");
      expect(await json(`${group}/bundle-error`)).toMatchObject({ kind: "missing", code: "ESTATE_BUNDLE_MISSING" });
    }
  }, GENERATION_TIMEOUT);
});

describe("session device fixtures", () => {
  /**
   * Session scenarios read with an X-Pulse-Device header. Unknown-enum fixtures are derived from all-optional, so they
   * carry its device block too; every other session fixture must lack `device`.
   */
  const withDeviceHeader = (name: string): boolean =>
    name === "all-optional.json" || name.startsWith("device-") || name.startsWith("unknown-enum-");

  test("every DEVICE_WRITE_DENIALS member has a device-denied fixture carrying that denial", async () => {
    expect(DEVICE_WRITE_DENIALS).toHaveLength(6);
    for (const denial of DEVICE_WRITE_DENIALS) {
      const { device } = await json(`session/device-denied-${denial}`);
      expect(device.denial).toBe(denial);
      expect(device.writes.ack && device.writes.silence).toBe(false);
      if (device.recognised) expect(device.id).toMatch(DEVICE_ID_PATTERN);
      else expect(device.id).toBeNull();
    }
    const denied = (await scenariosOf("session")).filter((name) => name.startsWith("device-denied-"));
    expect(denied).toEqual(DEVICE_WRITE_DENIALS.map((denial) => `device-denied-${denial}.json`).sort());
  }, GENERATION_TIMEOUT);

  test("device-writes-available is a recognised device with both writes and no denial", async () => {
    const { device } = await json("session/device-writes-available");
    expect(device).toMatchObject({ recognised: true, writes: { ack: true, silence: true }, denial: null });
    expect(device.id).toMatch(DEVICE_ID_PATTERN);
  }, GENERATION_TIMEOUT);

  test("session fixtures read without the header have no device member", async () => {
    const prefix = `${FIXTURES}session/`;
    const names = (await generated())
      .filter((file) => file.path.startsWith(prefix))
      .map((file) => file.path.slice(prefix.length));
    const headerless = names.filter((name) => !withDeviceHeader(name) && name !== "error-invalid-request.json");
    expect(headerless).toContain("typical.json");
    expect(headerless).toContain("writes-capabilities.json");
    for (const name of headerless) expect(Object.hasOwn(await json(`session/${name.slice(0, -5)}`), "device")).toBe(false);
  }, GENERATION_TIMEOUT);

  test("writes-capabilities advertises live-activity, push and writes; push-capability still only push", async () => {
    expect((await json("session/writes-capabilities")).contract.capabilities).toEqual(["live-activity", "push", "writes"]);
    expect((await json("session/push-capability")).contract.capabilities).toEqual(["push"]);
  }, GENERATION_TIMEOUT);
});

describe("max-size fixtures sit exactly at their caps", () => {
  test("overview", async () => {
    const limits = CONTRACT_LIMITS.overview;
    const body = await json("overview/max-size");
    const [host] = body.hosts;
    const [service] = host.services;
    expect(body.hosts).toHaveLength(limits.hosts);
    expect(body.hosts.reduce((sum: number, each: { services: unknown[] }) => sum + each.services.length, 0)).toBe(
      limits.servicesTotal,
    );
    expect(body.alerts).toHaveLength(limits.alerts);
    expect(host.activeAlerts).toHaveLength(limits.alerts);
    expect(service.activeAlerts).toHaveLength(limits.alerts);
    expect(body.signals).toHaveLength(limits.signals);
    expect(body.recentChecks).toHaveLength(limits.recentChecks);
    expect(host.checks).toHaveLength(limits.targetChecks);
    expect(service.checks).toHaveLength(limits.targetChecks);
    expect(host.addresses).toHaveLength(limits.hostAddresses);
    expect(body.engine.value.problems).toHaveLength(limits.engineProblems);
    expect(utf8Bytes(host.name)).toBe(limits.textBytes);
    expect(utf8Bytes(host.drilldownId)).toBe(limits.textBytes);
    expect(utf8Bytes(body.alerts[0].name)).toBe(limits.textBytes);
    expect(utf8Bytes(body.alerts[0].summary)).toBe(limits.messageBytes);
    // Nested caps are filled on one host and one service only.
    expect(body.hosts[1].checks).toHaveLength(0);
    expect(host.services[1].checks).toHaveLength(0);
    expect((await bytesOf("overview/max-size.json")).length).toBeLessThan(CONTRACT_LIMITS.body.plainBytes);
  }, GENERATION_TIMEOUT);

  test("alerts, estate and timeline", async () => {
    const alerts = await json("alerts/max-size");
    expect(alerts.alerts).toHaveLength(CONTRACT_LIMITS.alerts.alerts);
    expect(alerts.rules).toHaveLength(CONTRACT_LIMITS.alerts.rules);
    expect(alerts.silences).toHaveLength(CONTRACT_LIMITS.alerts.silences);

    const estate = await json("estate/max-size");
    expect(estate.liveTargets).toHaveLength(CONTRACT_LIMITS.estate.liveTargets);
    expect(estate.findings.value.findings).toHaveLength(CONTRACT_LIMITS.estate.findings);
    expect(estate.declaredVersusScraped.value).toHaveLength(CONTRACT_LIMITS.estate.declaredVersusScraped);

    const timeline = await json("timeline/max-size");
    expect(timeline.targets).toHaveLength(CONTRACT_LIMITS.timeline.targets);
    expect(timeline.domains).toHaveLength(CONTRACT_LIMITS.timeline.domains);
    expect(timeline.checkHistory.endpoints).toHaveLength(CONTRACT_LIMITS.timeline.checkEndpoints);

    for (const group of ["alerts", "estate", "timeline"]) {
      expect((await bytesOf(`${group}/max-size.json`)).length).toBeLessThan(CONTRACT_LIMITS.body.plainBytes);
    }
  }, GENERATION_TIMEOUT);

  test("history splits a product of two caps into one fixture per cap", async () => {
    const limits = CONTRACT_LIMITS.history;
    for (const group of ["history-estate", "history-target"]) {
      const series = await json(`${group}/max-size-series`);
      expect(series.series).toHaveLength(limits.series);
      expect(series.series[0].points).toHaveLength(1);

      const points = await json(`${group}/max-size-points`);
      expect(points.series).toHaveLength(1);
      expect(points.series[0].points).toHaveLength(limits.pointsPerSeries);
      const labels = Object.entries(points.series[0].labels as Record<string, string>);
      expect(labels).toHaveLength(limits.labels);
      for (const [key, value] of labels) {
        expect(utf8Bytes(key)).toBe(limits.labelKeyBytes);
        expect(utf8Bytes(value)).toBe(limits.labelValueBytes);
      }
    }

    const lanes = await json("history-alerts/max-size-lanes");
    expect(lanes.lanes).toHaveLength(limits.lanes);
    expect(new Set(lanes.lanes.map((lane: { id: string }) => lane.id)).size).toBe(limits.lanes);
    const intervals = await json("history-alerts/max-size-intervals");
    expect(intervals.lanes).toHaveLength(1);
    expect(intervals.lanes[0].intervals).toHaveLength(limits.intervalsPerLane);

    const checks = await json("history-checks/max-size");
    expect(checks.results).toHaveLength(limits.endpointResults);
    expect(checks.incidents).toHaveLength(limits.incidents);
  }, GENERATION_TIMEOUT);
});

describe("event fixtures", () => {
  test("every transcript opens with the retry hint and frames ticks with their event id", async () => {
    const typical = await text("events/stream-typical.sse");
    const tick = await json("events/tick-typical");
    const frames = typical.split("\n\n");
    expect(frames[0]).toBe(`retry: ${SSE_RETRY_MS}`);
    const lines = frames[1]!.split("\n");
    expect(lines.slice(0, 2)).toEqual([`id: ${GENERATION}:1`, "event: tick"]);
    expect(JSON.parse(lines[2]!.slice("data: ".length))).toEqual(tick);
    expect(frames[2]).toBe(": heartbeat");
    expect(frames[3]!.startsWith(`id: ${GENERATION}:2\nevent: tick\n`)).toBe(true);
    expect(typical.endsWith(": heartbeat\n\n")).toBe(true);

    for (const name of ["stream-resume-match", "stream-unknown-event"]) {
      expect((await text(`events/${name}.sse`)).startsWith(`retry: ${SSE_RETRY_MS}\n\n`)).toBe(true);
    }
  }, GENERATION_TIMEOUT);

  test("a resume at the current cycle gets no tick until the next cycle", async () => {
    const frames = (await text("events/stream-resume-match.sse")).split("\n\n");
    expect(frames[1]).toBe(": heartbeat");
    expect(frames[2]!.startsWith(`id: ${GENERATION}:2\nevent: tick\n`)).toBe(true);
  }, GENERATION_TIMEOUT);

  test("the unknown event sits between two ticks", async () => {
    const frames = (await text("events/stream-unknown-event.sse")).split("\n\n");
    expect(frames[2]).toBe(`id: ${GENERATION}:1\nevent: future-event\ndata: {"future":true}`);
    expect(frames[4]!.startsWith(`id: ${GENERATION}:2\nevent: tick\n`)).toBe(true);
  }, GENERATION_TIMEOUT);

  test("forward-compatible ticks add a view and unknown members to the typical tick", async () => {
    const tick = await json("events/tick-typical");
    const view = await json("events/tick-unknown-view");
    expect(view).toEqual({ ...tick, identities: { ...tick.identities, "future-view": tick.identities.overview } });
    const fields = await json("events/tick-unknown-fields");
    expect(fields.futureField).toEqual({ nested: true });
    expect(fields.observation.futureField).toEqual({ nested: true });
    expect(
      Object.values(fields.observation.sources as Record<string, object>).filter((source) => "futureField" in source),
    ).toHaveLength(1);
    const overview = await json("overview/unknown-fields");
    for (const holder of [overview, overview.hosts[0], overview.hosts[0].services[0], overview.alerts[0]]) {
      expect(holder.futureField).toEqual({ nested: true });
    }
  }, GENERATION_TIMEOUT);
});

describe("unknown-enum fixtures", () => {
  /** The fixture group each root type's unknown-enum fixtures belong to. */
  const GROUP_OF_ROOT: Readonly<Record<string, string>> = {
    SessionPayload: "session",
    OverviewSnapshotV2: "overview",
    AlertsPayload: "alerts",
    EstatePayload: "estate",
    TimelinePayload: "timeline",
    HistoryPayload: "history-estate",
    IntervalHistoryPayload: "history-alerts",
    EndpointHistoryPayload: "history-checks",
    LiveTick: "events",
    ErrorEnvelope: "errors",
    BundleErrorBody: "errors",
    PairingRedeemRequest: "push-pairing",
    PairingRedeemResponse: "push-pairing",
    DeviceRegistrationRequest: "push-device",
    DeviceRegistrationResponse: "push-device",
    PushPayload: "push-payload",
    MutationRefusal: "mutations-ack",
    LiveActivityPayload: "push-live-activity",
  };

  test("there is exactly one per enum fallback entry, in the group of its first path's root", async () => {
    const expected = ENUM_FALLBACKS.map(({ group, paths }) => {
      const root = paths[0]!.split(/[.[{(]/)[0]!;
      return `${FIXTURES}${GROUP_OF_ROOT[root]}/unknown-enum-${group}.json`;
    }).sort();
    const actual = (await generated())
      .map((file) => file.path)
      .filter((path) => path.includes("/unknown-enum-"))
      .sort();
    expect(actual).toEqual(expected);
    const index = await fixtureIndex();
    for (const entry of index.fixtures.filter((candidate) => candidate.scenario.startsWith("unknown-enum-"))) {
      // A request body with an unknown enum value is refused by the server; every other kind is read leniently.
      if (entry.kind === "request" && entry.expect === "reject") {
        expect(entry).toMatchObject({ rejection: "INVALID_REQUEST", webValidator: null });
      } else {
        expect(entry).toMatchObject({ expect: "accept", webValidator: null });
        expect(entry.rejection).toBeUndefined();
      }
    }
  }, GENERATION_TIMEOUT);

  test("each differs from its base only by the unknown value at the enum's path", async () => {
    expect((await json("alerts/unknown-enum-alert-state")).alerts[0].state).toBe("future-value");
    expect((await json("alerts/all-optional")).alerts[0].state).not.toBe("future-value");
    expect((await json("errors/unknown-enum-api-error-code")).code).toBe("future-value");
    expect((await json("errors/unknown-enum-bundle-error-kind")).kind).toBe("future-value");
    expect((await json("session/unknown-enum-auth-mode")).authMode).toBe("future-value");
    expect((await json("history-estate/unknown-enum-query-id")).queryId).toBe("future-value");
    expect((await json("history-checks/unknown-enum-interval-state")).incidents[0].state).toBe("future-value");

    // A variant path edits the element of that variant, wherever it sits in the array.
    const estate = await json("estate/unknown-enum-delivery-form");
    const managed = estate.estate.hosts.filter((host: { collectionClass: string }) => host.collectionClass === "managed-linux");
    expect(managed[0].detail.deliveryForm).toBe("future-value");

    // A closed key set gains a key carrying a copy of a known key's value.
    const tick = await json("events/tick-typical");
    const view = await json("events/unknown-enum-view-id");
    expect(view.identities).toEqual({ ...tick.identities, "future-value": tick.identities.alerts });
    expect(view.observation).toEqual(tick.observation);
  }, GENERATION_TIMEOUT);
});

describe("write stub runtime", () => {
  const scratchDirs = (): string[] => readdirSync(tmpdir()).filter((name) => name.startsWith("pulse-contract-")).sort();

  async function withStub<T>(options: Parameters<typeof createStubWriteRuntime>[0], fn: (stub: StubWriteRuntime) => Promise<T>): Promise<T> {
    const stub = await createStubWriteRuntime(options);
    try {
      return await fn(stub);
    } finally {
      await stub.close();
    }
  }

  test("a typical ack succeeds, an unknown credential is refused, and mutationBody pins the request id", async () => {
    const before = scratchDirs();
    const stub = await createStubWriteRuntime();
    try {
      const ok = (await mutationBody(
        await stub.post(MUTATION_PATHS.ack, typicalAckBody()), 200, { outcome: "succeeded" }, "mutations-ack/typical",
      )) as { outcome: string; requestId: string; result: { fingerprint: string; at: string } };
      expect(ok.outcome).toBe("succeeded");
      expect(ok.requestId).toBe(FIXTURE_REQUEST_ID);
      expect(ok.result).toEqual({ fingerprint: typicalAckBody().fingerprint, at: "2026-01-01T00:00:00.000Z" });

      const refused = (await mutationBody(
        await stub.post(MUTATION_PATHS.ack, typicalAckBody(), { "x-pulse-device": "A".repeat(43) }),
        401,
        { reason: "device-unauthorized" },
        "mutations-ack/error-device-unauthorized",
      )) as { code: string; details: { reason: string; requestId: string } };
      expect(refused.code).toBe("UNAUTHORIZED");
      expect(refused.details).toEqual({ reason: "device-unauthorized", requestId: FIXTURE_REQUEST_ID });

      // A mismatched expectation is a scenario error, not a silent fixture.
      await expect(
        mutationBody(await stub.post(MUTATION_PATHS.ack, typicalAckBody()), 401, { reason: "device-unauthorized" }, "x/y"),
      ).rejects.toMatchObject({ code: "SCENARIO_INVALID" });
    } finally {
      await stub.close();
      await stub.close(); // idempotent
    }
    expect(scratchDirs()).toEqual(before);
  });

  test("each knob drives its refusal or failure", async () => {
    await withStub({ degraded: "acks" }, async (stub) => {
      await mutationBody(await stub.post(MUTATION_PATHS.ack, typicalAckBody()), 503, { reason: "write-path-degraded" }, "k/acks");
    });
    await withStub({ degraded: "alertmanager" }, async (stub) => {
      const body = typicalSilenceBody(new Date(Date.now() + 3_600_000).toISOString());
      await mutationBody(await stub.post(MUTATION_PATHS.silence, body), 503, { reason: "write-path-degraded" }, "k/am");
    });
    await withStub({ auditFails: true }, async (stub) => {
      await mutationBody(await stub.post(MUTATION_PATHS.ack, typicalAckBody()), 503, { reason: "audit-unavailable" }, "k/audit");
    });
    await withStub({ alertmanager: "status-500" }, async (stub) => {
      const body = typicalSilenceBody(new Date(Date.now() + 3_600_000).toISOString());
      await mutationBody(await stub.post(MUTATION_PATHS.silence, body), 502, { reason: "upstream-upstream-status" }, "k/500");
    });
    await withStub({ alertmanager: "silence-missing" }, async (stub) => {
      await mutationBody(
        await stub.post(MUTATION_PATHS.expireSilence, { silenceId: FIXTURE_SILENCE_ID }),
        404,
        { reason: "silence-gone" },
        "k/missing",
      );
    });
    await withStub({ authMode: "none" }, async (stub) => {
      expect((await stub.post(MUTATION_PATHS.ack, typicalAckBody())).status).toBe(405);
    });
  });

  test("alertmanager timeout on silence create answers 504", async () => {
    await withStub({ alertmanager: "timeout" }, async (stub) => {
      const body = typicalSilenceBody(new Date(Date.now() + 3_600_000).toISOString());
      await mutationBody(await stub.post(MUTATION_PATHS.silence, body), 504, { reason: "upstream-timeout" }, "k/timeout");
    });
  }, 20_000);

  test("a typical silence create answers 201", async () => {
    await withStub({}, async (stub) => {
      const body = typicalSilenceBody(new Date(Date.now() + 3_600_000).toISOString());
      const out = (await mutationBody(await stub.post(MUTATION_PATHS.silence, body), 201, { outcome: "succeeded" }, "s/t")) as {
        result: { silenceId: string };
      };
      expect(out.result.silenceId).toBe(FIXTURE_SILENCE_ID);
    });
  });

  test("session reports the paired device, then the provider is reset", async () => {
    await withStub({}, async (stub) => {
      const res = await stub.session({ "x-pulse-device": stub.credential });
      expect(res.status).toBe(200);
      const body = (await res.json()) as { identity: unknown; device: unknown };
      expect(body.identity).not.toBeNull();
      expect(body.device).toEqual({ recognised: true, id: stub.deviceId, writes: { ack: true, silence: true }, denial: null });
      // No provider afterwards: the default reports push-inactive.
      const after = currentSessionDevice(new Headers({ "x-pulse-device": stub.credential }), null, "proxy-header");
      expect(after?.denial).toBe("push-inactive");
    });
  });

  test("the stub values are public-safe", () => {
    // RFC 5737 documentation range, and a key of exactly 32 characters.
    expect(FIXTURE_TRUSTED_PEER.startsWith("192.0.2.")).toBe(true);
    expect(FIXTURE_TRUSTED_CIDR).toBe("192.0.2.0/24");
    expect(FIXTURE_IDEMPOTENCY_KEY).toBe("A".repeat(32));
  });
});

describe("phone-write ack fixtures", () => {
  const ACK_RESPONSES = [
    "failed-write-failed", "refused-audit-unavailable", "refused-body-too-large", "refused-capability-false",
    "refused-cross-origin", "refused-cross-origin-header-dropped", "refused-device-repeated", "refused-device-unauthorized",
    "refused-idempotency-conflict", "refused-invalid-body", "refused-invalid-body-fields", "refused-missing-idempotency-key",
    "refused-untrusted-identity", "refused-write-path-degraded", "replayed", "succeeded",
  ];

  test("each group carries its request fixtures and the shared response rows", async () => {
    const names = (list: readonly string[]): string[] => list.map((name) => `${name}.json`).sort();
    expect(await scenariosOf("mutations-ack")).toEqual(
      names([
        ...ACK_RESPONSES, "failed-alert-not-firing", "request-reject-fingerprint-control", "request-reject-note-too-long",
        "request-reject-unknown-member", "request-typical", "request-with-note",
      ]),
    );
    expect(await scenariosOf("mutations-ack-remove")).toEqual(
      names([...ACK_RESPONSES, "request-reject-missing-fingerprint", "request-typical"]),
    );
  }, GENERATION_TIMEOUT);

  test("every error fixture carries the fixed request id and its reason's policy status", async () => {
    const index = await fixtureIndex();
    const entries = index.fixtures.filter((entry) => entry.group === "mutations-ack" || entry.group === "mutations-ack-remove");
    for (const entry of entries.filter((candidate) => candidate.kind === "error" && !candidate.scenario.startsWith("unknown-enum-"))) {
      const body = await json(`${entry.group}/${entry.scenario}`);
      expect(body.details.requestId).toBe(FIXTURE_REQUEST_ID);
      expect(entry.status).toBe(policyFor(body.details.reason).status);
      expect(body.code).toBe(policyFor(body.details.reason).code);
    }
    for (const entry of entries.filter((candidate) => candidate.kind === "request")) {
      expect(entry.expect).toBe(entry.scenario.startsWith("request-reject-") ? "reject" : "accept");
    }
  }, GENERATION_TIMEOUT);

  test("the note fixtures sit at and one past the code-point limit, ending in a two-byte character", async () => {
    const note: string = (await json("mutations-ack/request-with-note")).note;
    expect([...note].length).toBe(CONTRACT_LIMITS.mutation.noteMaxChars);
    expect(note.endsWith("\u00e9")).toBe(true);
    expect([...(await json("mutations-ack/request-reject-note-too-long")).note].length).toBe(CONTRACT_LIMITS.mutation.noteMaxChars + 1);
  }, GENERATION_TIMEOUT);

  test("the replayed scenario's second answer carries Idempotency-Replayed: true", async () => {
    const answer = await replayedAnswer(MUTATION_PATHS.ack, typicalAckBody, 200, "mutations-ack/replayed");
    expect(answer.replayedHeader).toBe("true");
    expect(answer.body).toEqual(await json("mutations-ack/replayed"));
  });

  test("a dropped device header with a bearer credential is refused 403 cross-origin", async () => {
    for (const group of ["mutations-ack", "mutations-ack-remove"]) {
      const entry = (await fixtureIndex()).fixtures.find(
        (candidate) => candidate.group === group && candidate.scenario === "refused-cross-origin-header-dropped",
      );
      expect(entry?.status).toBe(403);
      const body = await json(`${group}/refused-cross-origin-header-dropped`);
      expect(body.code).toBe("INVALID_REQUEST");
      expect(body.details.reason).toBe("cross-origin");
    }
  }, GENERATION_TIMEOUT);
});

describe("phone-write silence fixtures", () => {
  const SHARED_REFUSALS = [
    "refused-audit-unavailable", "refused-body-too-large", "refused-capability-false", "refused-cross-origin",
    "refused-cross-origin-header-dropped", "refused-device-repeated", "refused-device-unauthorized",
    "refused-idempotency-conflict", "refused-invalid-body", "refused-invalid-body-fields", "refused-missing-idempotency-key",
    "refused-untrusted-identity", "refused-write-path-degraded",
  ];
  const SILENCE_RESPONSES = [...SHARED_REFUSALS, "failed-upstream-timeout", "failed-upstream-upstream-status", "replayed", "succeeded"];
  const names = (list: readonly string[]): string[] => list.map((name) => `${name}.json`).sort();
  const rationaleBytes = (rationale: string): number => utf8Bytes(rationale);
  const RATIONALE_MAX_BYTES = CONTRACT_LIMITS.mutation.silenceCommentMaxBytes - utf8Bytes(CONTRACT_LIMITS.mutation.silenceCommentPrefix);

  test("each group carries its request fixtures and the response rows", async () => {
    expect(await scenariosOf("mutations-silence")).toEqual(
      names([
        ...SILENCE_RESPONSES, "request-max-matchers", "request-max-rationale", "request-reject-ends-past",
        "request-reject-ends-too-far", "request-reject-label-name", "request-reject-no-alertname",
        "request-reject-rationale-bytes", "request-reject-rationale-short", "request-reject-regex-member",
        "request-reject-too-many-matchers", "request-typical",
      ]),
    );
    expect(await scenariosOf("mutations-silence-expire")).toEqual(
      names([
        ...SILENCE_RESPONSES, "failed-silence-gone", "request-rationale-short", "request-reject-rationale-bytes",
        "request-typical", "request-with-rationale",
      ]),
    );
  }, GENERATION_TIMEOUT);

  test("statuses: create succeeds 201, expire 200, upstream failures 504 and 502, silence-gone 404", async () => {
    const index = await fixtureIndex();
    const status = (group: string, scenario: string): number | null | undefined =>
      index.fixtures.find((entry) => entry.group === group && entry.scenario === scenario)?.status;
    expect(status("mutations-silence", "succeeded")).toBe(201);
    expect(status("mutations-silence", "replayed")).toBe(201);
    expect(status("mutations-silence-expire", "succeeded")).toBe(200);
    expect(status("mutations-silence-expire", "failed-silence-gone")).toBe(404);
    for (const group of ["mutations-silence", "mutations-silence-expire"]) {
      expect(status(group, "failed-upstream-timeout")).toBe(504);
      expect(status(group, "failed-upstream-upstream-status")).toBe(502);
      expect((await json(`${group}/failed-upstream-upstream-status`)).details.reason).toBe("upstream-upstream-status");
    }
    expect((await json("mutations-silence/succeeded")).result).toEqual({ silenceId: FIXTURE_SILENCE_ID, endsAt: typicalSilenceBody().endsAt });
  }, GENERATION_TIMEOUT);

  test("request fixtures: reject scenarios are refused INVALID_REQUEST, the rest accepted", async () => {
    const index = await fixtureIndex();
    for (const entry of index.fixtures.filter((e) => e.kind === "request" && e.group.startsWith("mutations-silence"))) {
      const reject = entry.scenario.startsWith("request-reject-");
      expect(entry.expect).toBe(reject ? "reject" : "accept");
      if (reject) expect(entry.rejection).toBe("INVALID_REQUEST");
    }
  }, GENERATION_TIMEOUT);

  test("the rationale fixtures sit at the code-point limit, at and one past the byte ceiling", async () => {
    const max: string = (await json("mutations-silence/request-max-rationale")).rationale;
    expect([...max].length).toBe(CONTRACT_LIMITS.mutation.rationaleMaxChars);
    expect(rationaleBytes(max)).toBe(RATIONALE_MAX_BYTES);
    expect(RATIONALE_MAX_BYTES).toBe(504);
    for (const group of ["mutations-silence", "mutations-silence-expire"]) {
      const over: string = (await json(`${group}/request-reject-rationale-bytes`)).rationale;
      expect([...over].length).toBe(CONTRACT_LIMITS.mutation.rationaleMaxChars);
      expect(rationaleBytes(over)).toBeGreaterThan(RATIONALE_MAX_BYTES);
    }
    expect([...(await json("mutations-silence/request-reject-rationale-short")).rationale].length).toBe(
      CONTRACT_LIMITS.mutation.rationaleMinChars - 1,
    );
    expect((await json("mutations-silence/request-max-matchers")).matchers).toHaveLength(CONTRACT_LIMITS.mutation.matchersMax);
    expect((await json("mutations-silence/request-reject-too-many-matchers")).matchers).toHaveLength(CONTRACT_LIMITS.mutation.matchersMax + 1);
  }, GENERATION_TIMEOUT);

  test("every MutationReason is produced by a mutations-* fixture or listed in UNPRODUCED_REASONS, never both", async () => {
    const produced = new Set<string>();
    for (const file of await generated()) {
      if (!/^contract\/fixtures\/mutations-[^/]+\/(?!unknown-enum-)[^/]+\.json$/.test(file.path)) continue;
      const reason = JSON.parse(DECODER.decode(file.bytes))?.details?.reason;
      if (typeof reason === "string") produced.add(reason);
    }
    for (const reason of MUTATION_REASONS) {
      const listed = Object.hasOwn(UNPRODUCED_REASONS, reason);
      expect({ reason, covered: produced.has(reason) !== listed }).toEqual({ reason, covered: true });
      if (listed) expect(UNPRODUCED_REASONS[reason]?.trim().length ?? 0).toBeGreaterThan(0);
    }
    for (const reason of Object.keys(UNPRODUCED_REASONS)) expect(MUTATION_REASONS).toContain(reason as (typeof MUTATION_REASONS)[number]);
  }, GENERATION_TIMEOUT);
});
