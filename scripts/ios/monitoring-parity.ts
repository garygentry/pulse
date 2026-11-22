/**
 * Generates the iOS pin of the web's pure monitoring models:
 *   apps/ios/Packages/PulseKit/Tests/MonitoringCoreTests/Resources/web-monitoring-parity.json  (logic)
 *   apps/ios/Packages/PulseApp/Tests/MonitoringTests/Resources/web-monitoring-copy.json        (copy)
 *
 *   bun run ios:monitoring-parity           write both files
 *   bun run ios:monitoring-parity --check   exit 1 when a committed file differs
 *
 * Exit codes: 0 written or up to date, 1 drift (--check), 2 usage, 3 generation or I/O error.
 *
 * The generator is deterministic: it never reads the clock, a random source, the environment or the process
 * locale for any value it writes. Every `now` comes from a fixture or a synthetic constant below. Web symbols are
 * imported in place; the expected values are web outputs projected to identities, keys, counts and strings.
 */
import { mkdir, readFile, writeFile } from "node:fs/promises";
import { dirname, resolve } from "node:path";

import type {
  ActiveAlert,
  AlertHistoryLane,
  AlertsPayload,
  ApiErrorCode,
  DataAvailability,
  EstatePayload,
  IntervalHistoryPayload,
  OverviewSnapshotV2,
  RangeId,
  TargetIdentity,
  TargetStatus,
  TargetStatusEvidence,
  TimelinePayload,
} from "../../packages/web-data/src/wire/index";
import { CONTRACT_LIMITS } from "../../packages/web-data/src/contract/limits";
import { ERROR_MESSAGES } from "../../packages/web-data/src/wire/common";
import { COVERAGE_STATUS, DIFF_STATUS, SWIM_ROW_STATUS } from "../../apps/web/src/client/status/target-status";
import { cellLabel, rollupReason, serviceLabel } from "../../apps/web/src/client/a11y/status-labels";
import { createEstateClock, TZ_FALLBACK_MARKER } from "../../apps/web/src/client/format";
import { formatChartValue } from "../../apps/web/src/client/views/_shared/timeseries/chart-data";
import { formatLastGood, sourceStatusHeadline, sourceStatusViews } from "../../apps/web/src/client/views/alerts/degraded-model";
import { buildLanes, isAlertOwnLane, RANGE_MS } from "../../apps/web/src/client/views/alerts/detail/history-model";
import { safeHref } from "../../apps/web/src/client/views/alerts/detail/labels-annotations-model";
import { matcherExpression } from "../../apps/web/src/client/views/alerts/detail/silences-model";
import { FACET_DEFS, matchesFacets } from "../../apps/web/src/client/views/alerts/facets";
import {
  type FacetValues,
  facetValues,
  firingRows,
  HEARTBEAT_ALERTNAME,
  relatedByTarget,
  ruleFamily,
} from "../../apps/web/src/client/views/alerts/model";
import { explainRouting } from "../../apps/web/src/client/views/alerts/routing-explain";
import { formatAge, summaryText } from "../../apps/web/src/client/views/alerts/table/columns-model";
import { DEFAULT_HISTORY_RANGE, SEVERITY_TAXONOMY } from "../../apps/web/src/client/views/alerts/taxonomy";
import {
  decodeTriageRoute,
  encodeTriageState,
  type FacetKey,
  type FacetSelection,
  QUERY_KEYS,
} from "../../apps/web/src/client/views/alerts/url-state";
import {
  aggregateClassTotals,
  effectiveStatus as estateEffectiveStatus,
  NO_RATIONALE,
  rationaleText,
} from "../../apps/web/src/client/views/estate/coverage-model";
import {
  bucketBySeverity,
  distinctCodes,
  type Finding,
  filterFindings,
} from "../../apps/web/src/client/views/estate/findings-model";
import {
  buildCoverageIndex,
  buildTreeRows,
  CLASS_GROUPS,
  classifyHostCoverage,
  classifyIn,
  type TreeRow,
} from "../../apps/web/src/client/views/estate/inventory-model";
import { filterEstate } from "../../apps/web/src/client/views/estate/search-model";
import { NO_TARGET_ALERTS_TEXT } from "../../apps/web/src/client/views/overview/drawer/AlertList";
import { AVAILABILITY_LABEL } from "../../apps/web/src/client/views/overview/drawer/format";
import { effectiveStatus as overviewEffectiveStatus } from "../../apps/web/src/client/views/overview/freshness";
import { NO_HOSTS_TITLE } from "../../apps/web/src/client/views/overview/grid/OverviewGrid";
import {
  HISTORY_UNAVAILABLE_MESSAGE,
  historyErrorCode,
  historyErrorMessage,
  historyErrorRetryable,
} from "../../apps/web/src/client/views/overview/history";
import {
  DEFAULT_OVERVIEW_PREFERENCES,
  type GroupMode,
  type HistoryErrorCode,
  MAX_COLLAPSED_GROUP_IDS,
  MAX_PREFERENCE_ID_LENGTH,
  OVERVIEW_COLLATOR,
  type OverviewPreferencesV1,
  type SortMode,
} from "../../apps/web/src/client/views/overview/model";
import { reconcileOverviewPreferences } from "../../apps/web/src/client/views/overview/preferences";
import { ALERT_STATE_STALE_TEXT, NO_FIRING_ALERTS_TEXT } from "../../apps/web/src/client/views/overview/ribbon/FiringRibbon";
import {
  COVERAGE_UNAVAILABLE_MESSAGE,
  deriveOverviewModel,
  deriveOverviewStats,
  UNNAMED_ALERT,
} from "../../apps/web/src/client/views/overview/selectors";
import {
  evidenceQualifier,
  LAST_GOOD_UNAVAILABLE_TEXT,
  lastGoodLabel,
  STAT_UNAVAILABLE_TEXT,
} from "../../apps/web/src/client/views/overview/stats/format";
import { safeGrafanaHref } from "../../apps/web/src/client/views/timeline/detail-model";
import { problemHostKeys } from "../../apps/web/src/client/views/timeline/evidence";
import {
  buildLaneTree,
  type LaneNode,
  type LaneTree,
  orderHosts,
  targetKey,
} from "../../apps/web/src/client/views/timeline/model";
import { buildSeverityRows, type SwimInterval } from "../../apps/web/src/client/views/timeline/swimlane-pack";
import { swimIntervalHref, swimIntervalText } from "../../apps/web/src/client/views/timeline/swimlane-model";
import {
  pausedWindowOutOfHistoryText,
  pausedWindowOutsideHistory,
  TIMELINE_QUERY_KEYS,
} from "../../apps/web/src/client/views/timeline/url-state";
import { readCommitted } from "./status-tables";

export { readCommitted } from "./status-tables";

// ---------------------------------------------------------------------------------------------
// Constants and types
// ---------------------------------------------------------------------------------------------

/** Repository-relative output paths. */
export const OUTPUT_PATHS = {
  core: "apps/ios/Packages/PulseKit/Tests/MonitoringCoreTests/Resources/web-monitoring-parity.json",
  copy: "apps/ios/Packages/PulseApp/Tests/MonitoringTests/Resources/web-monitoring-copy.json",
} as const;

/** Bumped only if the JSON shape changes; `WebParityTests` and `CopyParityTests` assert it. */
export const FORMAT_VERSION = 1 as const;

/** The failure message of the freshness test and of `--check`. */
export const DRIFT_MESSAGE =
  "web monitoring models changed; run `bun run ios:monitoring-parity` and commit web-monitoring-parity.json and web-monitoring-copy.json";

/** A rendered file larger than this is a generation error. */
export const MAX_OUTPUT_BYTES = 8 * 1024 * 1024;

/** Interval lists under max-size inputs are truncated to this many head entries. */
export const MAX_SIZE_HEAD = 64;

const REPO_ROOT = resolve(import.meta.dir, "..", "..");

/** Areas of the core file, in no particular order (keys are sorted on output). */
export type CoreArea =
  | "routingTaxonomy" | "firingRows" | "facets" | "related" | "alertLanes" | "silences" | "alertRows"
  | "alertRoutes" | "safeLinks" | "overviewModel" | "overviewEffectiveStatus" | "estateSearch" | "inventory"
  | "coverage" | "estateEffectiveStatus" | "findings" | "laneTree" | "problemHosts" | "severityRows" | "swimHref"
  | "timelineRoutes" | "clock" | "collator" | "historyErrors" | "chartValue" | "indirections" | "wire";

/** Areas of the copy file. */
export type CopyArea =
  | "copy" | "sourceHeadlines" | "historyMessages" | "availabilityLabels" | "a11yLabels" | "swimText"
  | "timelineText" | "overviewPreferences";

/** JSON-safe values. A non-finite number or `undefined` anywhere is a generation error. */
export type JsonValue = null | boolean | number | string | readonly JsonValue[] | { readonly [key: string]: JsonValue };
export type JsonObject = { readonly [key: string]: JsonValue };

/** One `contract/index.json` fixture entry (only the fields the generator reads). */
export interface IndexEntry {
  readonly operation: string;
  readonly kind: string;
  readonly expect: string;
  readonly scenario: string;
  readonly path: string;
  readonly status: number;
}

/** A reference to one `contract/index.json` entry. */
export interface FixtureRef {
  readonly operation: string;
  readonly scenario: string;
  readonly path: string;
}

/** Where a case's input comes from. The Swift side resolves it with `ParityInputs`. */
export type ParityInput =
  | { readonly kind: "none" }
  | ({ readonly kind: "fixture" } & FixtureRef)
  /** Several payloads; a `null` part means "absent" (for example a missing timeline index). */
  | { readonly kind: "fixtures"; readonly parts: { readonly [part: string]: FixtureRef | null } }
  /** A synthetic payload or value, written in full. */
  | { readonly kind: "inline"; readonly operation: string | null; readonly value: JsonValue };

/** One parity case. */
export interface ParityCase {
  /** Unique within its area. Swift uses it as the test-case description. */
  readonly id: string;
  readonly input: ParityInput;
  /** Arguments other than the input payloads (selection, query, now, zone, …); `{}` when none. */
  readonly args: JsonObject;
  /** The projected web result. */
  readonly expected: JsonValue;
}

/** A deliberate, requirement-mandated difference from the web value. */
export interface AppDifference {
  readonly area: CoreArea;
  readonly code: string;
  readonly field: string;
  readonly app: JsonValue;
  readonly reason: string;
}

/** One output document. */
export interface ParityDocument<Area extends string> {
  readonly formatVersion: typeof FORMAT_VERSION;
  readonly contract: { readonly major: number; readonly minor: number };
  readonly differences: readonly AppDifference[];
  readonly cases: { readonly [A in Area]: readonly ParityCase[] };
}

/** Context passed to every area builder. Fixture bodies are read once and cached. */
export interface BuildContext {
  readonly repoRoot: string;
  /** Accepted parity fixtures for `operation`, with their parsed bodies, in scenario order. */
  fixtures(operation: string): Promise<readonly { readonly ref: FixtureRef; readonly body: unknown }[]>;
  /** One fixture by operation and scenario. Throws `MonitoringParityError` when it is absent. */
  fixture(operation: string, scenario: string): Promise<{ readonly ref: FixtureRef; readonly body: unknown }>;
}

/** Builds one area's cases. Must be pure apart from `ctx` reads. */
export type AreaBuilder = (ctx: BuildContext) => Promise<readonly ParityCase[]>;

/** Generation failure: missing fixture, bad index, unrepresentable value, duplicate id, oversize output. */
export class MonitoringParityError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "MonitoringParityError";
  }
}

/** Requirement-over-web differences. The only entries are ones a product requirement forces: the app offers a
 *  retry for `INVALID_REQUEST` history failures, which the web treats as non-retryable. */
export const APP_DIFFERENCES: readonly AppDifference[] = [
  { area: "historyErrors", code: "INVALID_REQUEST", field: "retryable", app: true, reason: "REQ-HIST-05" },
];

/** `CONTRACT_LIMITS` path → `ContractLimits` member. */
export const LIMIT_MAP: Readonly<Record<string, readonly [view: string, key: string]>> = {
  alerts: ["alerts", "alerts"],
  rules: ["alerts", "rules"],
  silences: ["alerts", "silences"],
  overviewHosts: ["overview", "hosts"],
  overviewServices: ["overview", "servicesTotal"],
  overviewAlerts: ["overview", "alerts"],
  targetActiveAlerts: ["overview", "alerts"],
  signals: ["overview", "signals"],
  recentChecks: ["overview", "recentChecks"],
  targetChecks: ["overview", "targetChecks"],
  hostAddresses: ["overview", "hostAddresses"],
  liveTargets: ["estate", "liveTargets"],
  findings: ["estate", "findings"],
  declaredVersusScraped: ["estate", "declaredVersusScraped"],
  timelineTargets: ["timeline", "targets"],
  timelineDomains: ["timeline", "domains"],
  checkEndpoints: ["timeline", "checkEndpoints"],
};

/** Scenarios that produce parity cases. `unknown-fields` only tests decoding tolerance and is excluded. */
export const PARITY_SCENARIO = /^(typical|empty|all-optional|max-size(-[a-z]+)?|unknown-enum-[a-z-]+)$/;

/** The operations the parity areas read. */
export const PARITY_OPERATIONS = {
  overview: "GET /api/overview",
  alerts: "GET /api/alerts",
  estate: "GET /api/estate",
  timeline: "GET /api/timeline",
  historyAlerts: "GET /api/history/alerts",
} as const;

/** Scenarios every parity operation must have (multi-input areas pair on them). */
const REQUIRED_SCENARIOS = ["typical", "empty"] as const;

// ---------------------------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------------------------

/** Code-unit order, independent of locale. */
function compareCodeUnits(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0;
}

/** Recursively rebuilds objects with sorted keys; arrays and scalars pass through. */
function sortKeys(value: unknown): unknown {
  if (Array.isArray(value)) return value.map(sortKeys);
  if (value !== null && typeof value === "object") {
    const sorted: Record<string, unknown> = {};
    for (const key of Object.keys(value).sort(compareCodeUnits)) {
      sorted[key] = sortKeys((value as Record<string, unknown>)[key]);
    }
    return sorted;
  }
  return value;
}

/** Throws `MonitoringParityError` naming the first non-JSON-safe path in `value`. */
function assertJsonSafe(value: unknown, where: string, path = "$"): void {
  if (value === null || typeof value === "boolean" || typeof value === "string") return;
  if (typeof value === "number") {
    if (!Number.isFinite(value)) throw new MonitoringParityError(`${where}: not JSON-safe at ${path}`);
    return;
  }
  if (Array.isArray(value)) {
    value.forEach((item, index) => assertJsonSafe(item, where, `${path}[${index}]`));
    return;
  }
  if (typeof value === "object") {
    const proto = Object.getPrototypeOf(value);
    if (proto !== Object.prototype && proto !== null) {
      throw new MonitoringParityError(`${where}: not JSON-safe at ${path}`);
    }
    for (const [key, item] of Object.entries(value)) assertJsonSafe(item, where, `${path}.${key}`);
    return;
  }
  throw new MonitoringParityError(`${where}: not JSON-safe at ${path}`);
}

/** A deep copy through JSON, for inline inputs built from fixture bodies. */
/** A deep copy of a JSON-shaped web value, typed for an expected value; `assertJsonSafe` checks it later. */
function toJson(value: unknown): JsonValue {
  return JSON.parse(JSON.stringify(value)) as JsonValue;
}

function cloneJson<T>(value: T): T {
  return JSON.parse(JSON.stringify(value)) as T;
}

function fixtureInput(ref: FixtureRef): ParityInput {
  return { kind: "fixture", operation: ref.operation, scenario: ref.scenario, path: ref.path };
}

/** An input with a case-id stem: a fixture's scenario or `synthetic/<name>` for an inline payload. */
interface NamedInput<T> {
  readonly stem: string;
  readonly input: ParityInput;
  readonly body: T;
}

function namedFixture<T>(entry: { readonly ref: FixtureRef; readonly body: unknown }): NamedInput<T> {
  return { stem: entry.ref.scenario, input: fixtureInput(entry.ref), body: entry.body as T };
}

function namedInline<T>(name: string, operation: string | null, body: T): NamedInput<T> {
  return { stem: `synthetic/${name}`, input: { kind: "inline", operation, value: body as JsonValue }, body };
}

const ISO = (epochMs: number): string => new Date(epochMs).toISOString();

// ---------------------------------------------------------------------------------------------
// Index and fixtures
// ---------------------------------------------------------------------------------------------

/** Reads and validates `contract/index.json` (formatVersion 1). Throws `MonitoringParityError` otherwise. */
export async function loadIndex(
  repoRoot: string,
): Promise<{ readonly contract: { major: number; minor: number }; readonly fixtures: readonly IndexEntry[] }> {
  let raw: unknown;
  try {
    raw = JSON.parse(await readFile(resolve(repoRoot, "contract/index.json"), "utf8"));
  } catch (error) {
    throw new MonitoringParityError(`contract/index.json: ${error instanceof Error ? error.message : String(error)}`);
  }
  if (raw === null || typeof raw !== "object") throw new MonitoringParityError("contract/index.json: not an object");
  const index = raw as { formatVersion?: unknown; contract?: unknown; fixtures?: unknown };
  if (index.formatVersion !== 1) {
    throw new MonitoringParityError(`contract/index.json: formatVersion ${String(index.formatVersion)} is not 1`);
  }
  const contract = index.contract as { major?: unknown; minor?: unknown } | undefined;
  if (contract === undefined || typeof contract.major !== "number" || typeof contract.minor !== "number") {
    throw new MonitoringParityError("contract/index.json: missing contract version");
  }
  if (!Array.isArray(index.fixtures)) throw new MonitoringParityError("contract/index.json: fixtures is not an array");
  const fixtures = index.fixtures.map((entry, i): IndexEntry => {
    const e = entry as Record<string, unknown>;
    for (const field of ["operation", "kind", "expect", "scenario", "path"] as const) {
      if (typeof e[field] !== "string") {
        throw new MonitoringParityError(`contract/index.json: fixtures[${i}].${field} is not a string`);
      }
    }
    return {
      operation: e.operation as string,
      kind: e.kind as string,
      expect: e.expect as string,
      scenario: e.scenario as string,
      path: e.path as string,
      status: typeof e.status === "number" ? e.status : 0,
    };
  });
  return { contract: { major: contract.major, minor: contract.minor }, fixtures };
}

/** The accepted parity fixtures of `operation`, sorted by scenario in code-unit order. */
export function parityFixtures(entries: readonly IndexEntry[], operation: string): readonly IndexEntry[] {
  return entries
    .filter((e) => e.operation === operation && e.kind === "response" && e.expect === "accept" && PARITY_SCENARIO.test(e.scenario))
    .sort((a, b) => compareCodeUnits(a.scenario, b.scenario));
}

function createContext(repoRoot: string, entries: readonly IndexEntry[]): BuildContext {
  const bodies = new Map<string, Promise<unknown>>();
  const body = (path: string): Promise<unknown> => {
    let cached = bodies.get(path);
    if (cached === undefined) {
      cached = (async () => {
        try {
          return JSON.parse(await readFile(resolve(repoRoot, "contract", path), "utf8")) as unknown;
        } catch (error) {
          throw new MonitoringParityError(`${path}: ${error instanceof Error ? error.message : String(error)}`);
        }
      })();
      bodies.set(path, cached);
    }
    return cached;
  };
  const refOf = (e: IndexEntry): FixtureRef => ({ operation: e.operation, scenario: e.scenario, path: e.path });
  return {
    repoRoot,
    async fixtures(operation) {
      return Promise.all(parityFixtures(entries, operation).map(async (e) => ({ ref: refOf(e), body: await body(e.path) })));
    },
    async fixture(operation, scenario) {
      const entry = parityFixtures(entries, operation).find((e) => e.scenario === scenario);
      if (entry === undefined) throw new MonitoringParityError(`${operation}: no ${scenario} fixture`);
      return { ref: refOf(entry), body: await body(entry.path) };
    },
  };
}

// ---------------------------------------------------------------------------------------------
// Alerts helpers
// ---------------------------------------------------------------------------------------------

/** Every rule's `deadman` flag cleared, so the web's `firingRows`/`facetValues` keep heartbeat rows.
 *  Throws `MonitoringParityError` when any alert is named `DeadMansSwitch` (the web fallback would still drop it). */
export function neutraliseHeartbeat(payload: AlertsPayload): AlertsPayload {
  if (payload.alerts.some((a) => a.name === HEARTBEAT_ALERTNAME)) {
    throw new MonitoringParityError(`an alert is named ${HEARTBEAT_ALERTNAME}; the web fallback would drop it`);
  }
  return { ...payload, rules: payload.rules.map((r) => ({ ...r, deadman: false })) };
}

const FACET_KEY_ORDER: readonly FacetKey[] = FACET_DEFS.map((d) => d.key);

const EMPTY_SELECTION: FacetSelection = { severity: [], state: [], group: [], hostService: [], ruleFamily: [], ack: [] };

function selectionOf(partial: Partial<Record<FacetKey, readonly string[]>>): FacetSelection {
  return { ...EMPTY_SELECTION, ...partial } as FacetSelection;
}

/** Only the facets with a value, in facet order. */
function compactSelection(sel: FacetSelection): JsonObject {
  const out: Record<string, JsonValue> = {};
  for (const key of FACET_KEY_ORDER) if (sel[key].length > 0) out[key] = [...sel[key]];
  return out;
}

/** `severity=critical,warning&state=firing`, or `none` for the empty selection. */
function selectionId(sel: FacetSelection): string {
  const parts = FACET_KEY_ORDER.filter((k) => sel[k].length > 0).map((k) => `${k}=${sel[k].join(",")}`);
  return parts.length === 0 ? "none" : parts.join("&");
}

/** The `matches` selections for a payload: empty; each facet's first value alone; the first two severity values
 *  (OR); first severity + first state (AND); `{severity: ["nonexistent"]}`; and `{ack: ["acked"]}`. Duplicates
 *  (by id) are dropped, first kept. */
export function facetSelections(values: FacetValues): readonly FacetSelection[] {
  const out: FacetSelection[] = [EMPTY_SELECTION];
  for (const key of FACET_KEY_ORDER) {
    const first = values[key][0];
    if (first !== undefined) out.push(selectionOf({ [key]: [first] }));
  }
  if (values.severity.length >= 2) out.push(selectionOf({ severity: values.severity.slice(0, 2) }));
  const sev = values.severity[0];
  const state = values.state[0];
  if (sev !== undefined && state !== undefined) out.push(selectionOf({ severity: [sev], state: [state] }));
  out.push(selectionOf({ severity: ["nonexistent"] }));
  out.push(selectionOf({ ack: ["acked"] }));
  const seen = new Set<string>();
  return out.filter((sel) => {
    const id = selectionId(sel);
    if (seen.has(id)) return false;
    seen.add(id);
    return true;
  });
}

/** `alerts/typical.json` with a heartbeat alert inserted at index 1 (no contract fixture fires one). */
function heartbeatPayload(typical: AlertsPayload): AlertsPayload {
  const first = typical.alerts[0];
  if (first === undefined) throw new MonitoringParityError("GET /api/alerts: typical fixture has no alerts");
  const heartbeat: ActiveAlert = {
    ...first,
    fingerprint: "0f0f0f0f0f0f0f0f",
    name: "PulseDeadman",
    severity: "deadman",
    labels: { alertname: "PulseDeadman" },
    target: null,
    group: null,
  };
  if (!typical.rules.some((r) => r.deadman && r.name === heartbeat.name)) {
    throw new MonitoringParityError("GET /api/alerts: typical fixture has no PulseDeadman deadman rule");
  }
  const alerts = [...typical.alerts];
  alerts.splice(1, 0, heartbeat);
  return { ...cloneJson(typical), alerts: cloneJson(alerts) };
}

/** The severities the app normaliser must treat as unknown (exact, case-sensitive, no trimming). */
const SEVERITY_VARIANTS = ["Critical", " critical", "", "page"] as const;

/** `alerts/typical.json` with its first alerts' severities replaced by the variants. */
function severityVariantsPayload(typical: AlertsPayload): AlertsPayload {
  const copy = cloneJson(typical);
  if (copy.alerts.length < SEVERITY_VARIANTS.length) {
    throw new MonitoringParityError("GET /api/alerts: typical fixture has too few alerts for severity variants");
  }
  const alerts = copy.alerts.map((a, i) => (i < SEVERITY_VARIANTS.length ? { ...a, severity: SEVERITY_VARIANTS[i] as string } : a));
  return { ...copy, alerts };
}

async function alertsInputs(ctx: BuildContext, extra: { heartbeat?: boolean; variants?: boolean } = {}): Promise<NamedInput<AlertsPayload>[]> {
  const inputs = (await ctx.fixtures(PARITY_OPERATIONS.alerts)).map((e) => namedFixture<AlertsPayload>(e));
  const typical = (await ctx.fixture(PARITY_OPERATIONS.alerts, "typical")).body as AlertsPayload;
  if (extra.heartbeat === true) inputs.push(namedInline("heartbeat", PARITY_OPERATIONS.alerts, heartbeatPayload(typical)));
  if (extra.variants === true) {
    inputs.push(namedInline("severity-variants", PARITY_OPERATIONS.alerts, severityVariantsPayload(typical)));
  }
  return inputs;
}

/** Runs `fn`, rethrowing a web failure as `<area>/<id>: <message>`. */
function web<T>(area: string, id: string, fn: () => T): T {
  try {
    return fn();
  } catch (error) {
    if (error instanceof MonitoringParityError) throw error;
    throw new MonitoringParityError(`${area}/${id}: ${error instanceof Error ? error.message : String(error)}`);
  }
}

// ---------------------------------------------------------------------------------------------
// Synthetic inputs
// ---------------------------------------------------------------------------------------------

const CLOCK_ZONES = ["UTC", "America/New_York", "Europe/London", "Australia/Lord_Howe", "Asia/Kolkata", "Mars/Olympus", ""] as const;
const CLOCK_INSTANTS = [
  "2026-03-08T06:59:59Z", "2026-03-08T07:00:00Z",
  "2026-11-01T05:59:59Z", "2026-11-01T06:00:00Z",
  "2026-03-29T00:59:59Z", "2026-03-29T01:00:00Z",
  "2026-04-05T14:59:59Z", "2026-04-05T15:00:00Z",
  "2026-12-31T23:59:59Z", "not-a-time",
] as const;
const CLOCK_NOW = "2026-03-08T07:00:00Z";
/** Relative-time offsets in seconds; each is applied both before and after `CLOCK_NOW`. */
const CLOCK_RELATIVE_OFFSETS = [90, 59, 0, 300, 10_800, 172_800] as const;

const COLLATOR_PAIRS: readonly (readonly [string, string])[] = [
  ["host2", "host10"], ["web01", "web1"], ["a", "A"], ["A", "a"], ["é", "e"], ["Web", "web"], ["x-2", "x-10"],
  ["svc:web01/api", "svc:web01/API"], ["", "a"], ["a", "b"], ["10", "9"], ["ß", "ss"],
];

const AGE_STARTS_AT = "2026-03-01T00:00:00Z";
const AGE_OFFSETS = [0, 59, 60, 3_599, 3_600, 86_399, 86_400, -10] as const;

const CHART_UNITS = ["count", "bytes", "seconds", "percent", "scalar", "milliseconds", "state"] as const;
const CHART_VALUES: readonly (number | "NaN")[] = [
  0, 0.25, 1.234, 42.1, -42.1, 950, 999.6, 1010, 1536, 1610612736, 0.0002, 42, 600, 10800, 1234567, 1e13, "NaN",
];

const TARGET_STATUSES = ["ok", "warning", "critical", "unknown", "suppressed"] as const;
const AVAILABILITY_STATES = Object.keys(AVAILABILITY_LABEL) as DataAvailability["state"][];

const HISTORY_ERROR_CODES = [
  "INVALID_REQUEST", "QUERY_NOT_FOUND", "TARGET_NOT_FOUND", "QUERY_NOT_APPLICABLE", "RANGE_UNSUPPORTED",
  "HISTORY_OVERLOADED", "SOURCE_UNAVAILABLE", "SOURCE_TIMEOUT", "HISTORY_LIMIT_EXCEEDED", "HISTORY_CANCELLED",
  "MODEL_CHANGED", "INTERNAL_ERROR",
] as const satisfies readonly HistoryErrorCode[];
/** A typecheck error when a `HistoryErrorCode` is added to the web and not listed above. */
const HISTORY_ERROR_CODES_COMPLETE: Exclude<HistoryErrorCode, (typeof HISTORY_ERROR_CODES)[number]> extends never
  ? true
  : never = true;
void HISTORY_ERROR_CODES_COMPLETE;

const BUNDLE_ERROR_CODES = (Object.keys(ERROR_MESSAGES) as (keyof typeof ERROR_MESSAGES)[])
  .filter((code) => code.startsWith("ESTATE_BUNDLE_"))
  .sort(compareCodeUnits);

const RANGE_IDS = (Object.keys(RANGE_MS) as RangeId[]).sort((a, b) => RANGE_MS[a] - RANGE_MS[b]);

const GROUP_MODES: readonly GroupMode[] = ["class", "status", "name"];
const SORT_MODES: readonly SortMode[] = ["class", "status", "name"];

function syntheticAvailability(state: string, lastGoodAt: string | null = null): DataAvailability {
  return { state, source: "rendered-estate", lastGoodAt, message: null } as DataAvailability;
}

function reduceAvailability(a: DataAvailability): JsonObject {
  return { state: a.state, lastGoodAt: a.lastGoodAt, message: a.message };
}

// ---------------------------------------------------------------------------------------------
// Core area builders
// ---------------------------------------------------------------------------------------------

const routingTaxonomy: AreaBuilder = async () => {
  const cases: ParityCase[] = [
    {
      id: "taxonomy",
      input: { kind: "none" },
      args: {},
      expected: { taxonomy: toJson(SEVERITY_TAXONOMY), defaultHistoryRange: DEFAULT_HISTORY_RANGE },
    },
  ];
  for (const severity of ["critical", "warning", "info", "deadman", "page", "unknown", ...SEVERITY_VARIANTS.slice(0, 3)]) {
    const intent = web("routingTaxonomy", severity, () => explainRouting(severity));
    // The web's routing panel shows the heartbeat text for an unmatched raw "deadman" severity and the
    // unmatched-severity text otherwise; a matched severity has no special case.
    const specialCase = intent.matched ? null : severity === "deadman" ? "heartbeat" : "unknownSeverity";
    cases.push({
      id: `severity=${encodeURIComponent(severity)}`,
      input: { kind: "none" },
      args: { severity },
      expected: { intent: toJson(intent), specialCase },
    });
  }
  return cases;
};

const firingRowsArea: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await alertsInputs(ctx, { heartbeat: true })) {
    const rows = body.alerts.map((a) => a.fingerprint);
    const webRows = web("firingRows", stem, () => firingRows(body)).map((a) => a.fingerprint);
    const kept = new Set(webRows);
    const heartbeatPositions = rows.flatMap((fp, i) => (kept.has(fp) ? [] : [i]));
    cases.push({ id: stem, input, args: {}, expected: { rows, webRows, heartbeatPositions } });
  }
  return cases;
};

const facets: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [
    { id: "defs", input: { kind: "none" }, args: {}, expected: FACET_DEFS.map(({ key, label }) => ({ key, label })) },
  ];
  for (const { stem, input, body } of await alertsInputs(ctx, { heartbeat: true, variants: true })) {
    const p = neutraliseHeartbeat(body);
    const values = web("facets", stem, () => facetValues(p));
    cases.push({ id: `${stem}/values`, input, args: {}, expected: toJson(values) });
    const families: Record<string, string> = {};
    for (const a of body.alerts) families[a.fingerprint] = web("facets", stem, () => ruleFamily(body, a));
    cases.push({ id: `${stem}/families`, input, args: {}, expected: families });
    for (const sel of facetSelections(values)) {
      const fingerprints = p.alerts.filter((a) => matchesFacets(p, a, sel)).map((a) => a.fingerprint);
      cases.push({
        id: `${stem}/matches/${selectionId(sel)}`,
        input,
        args: { selection: compactSelection(sel) },
        expected: { selection: compactSelection(sel), fingerprints },
      });
    }
  }
  return cases;
};

function targetId(t: TargetIdentity | null): string {
  return t === null ? "null" : `${t.kind}|${t.id}`;
}

const related: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await alertsInputs(ctx)) {
    const targets: (TargetIdentity | null)[] = [];
    const seen = new Set<string>();
    for (const a of body.alerts) {
      if (a.target === null || seen.has(targetId(a.target)) || targets.length >= 16) continue;
      seen.add(targetId(a.target));
      targets.push(a.target);
    }
    targets.push(null);
    for (const target of targets) {
      const fps = web("related", stem, () => relatedByTarget(body, target)).map((a) => a.fingerprint);
      cases.push({
        id: `${stem}/target=${targetId(target)}`,
        input,
        args: { target: target === null ? null : { kind: target.kind, id: target.id } },
        expected: fps,
      });
    }
  }
  return cases;
};

const silencesArea: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await alertsInputs(ctx)) {
    const expected: Record<string, string[]> = {};
    for (const s of body.silences) expected[s.id] = s.matchers.map((m) => web("silences", stem, () => matcherExpression(m)));
    cases.push({ id: stem, input, args: {}, expected });
  }
  return cases;
};

const alertRows: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await alertsInputs(ctx)) {
    const now = Date.parse(body.generatedAt);
    if (Number.isNaN(now)) throw new MonitoringParityError(`alertRows/${stem}: unparseable generatedAt`);
    const expected: Record<string, JsonObject> = {};
    for (const a of body.alerts) {
      expected[a.fingerprint] = { age: formatAge(a.startsAt, now), summary: summaryText(a) };
    }
    cases.push({ id: stem, input, args: { now: body.generatedAt }, expected });
  }
  const start = Date.parse(AGE_STARTS_AT);
  for (const offset of AGE_OFFSETS) {
    const now = ISO(start + offset * 1000);
    cases.push({
      id: `synthetic/age=${offset}`,
      input: { kind: "none" },
      args: { startsAt: AGE_STARTS_AT, now },
      expected: { age: formatAge(AGE_STARTS_AT, start + offset * 1000) },
    });
  }
  cases.push({
    id: "synthetic/age=unparseable",
    input: { kind: "none" },
    args: { startsAt: "not-a-time", now: AGE_STARTS_AT },
    expected: { age: formatAge("not-a-time", start) },
  });
  return cases;
};

function preferences(groupBy: GroupMode, sortBy: SortMode, collapsed: readonly string[] = []): OverviewPreferencesV1 {
  return { ...DEFAULT_OVERVIEW_PREFERENCES, groupBy, sortBy, collapsedGroupIds: collapsed };
}

/** `OverviewStats` with every `availability` reduced to `{state, lastGoodAt, message}`. */
function projectStats(snapshot: OverviewSnapshotV2): JsonValue {
  const stats = deriveOverviewStats(snapshot);
  return toJson({
    hosts: stats.hosts,
    services: stats.services,
    firing: stats.firing,
    silenced: stats.silenced,
    inhibited: stats.inhibited,
    coverage: { ...stats.coverage, availability: reduceAvailability(stats.coverage.availability) },
    engine: { ...stats.engine, availability: reduceAvailability(stats.engine.availability) },
  });
}

const overviewModel: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const entry of await ctx.fixtures(PARITY_OPERATIONS.overview)) {
    const { stem, input, body } = namedFixture<OverviewSnapshotV2>(entry);
    const stats = web("overviewModel", stem, () => projectStats(body));
    for (const groupBy of GROUP_MODES) {
      for (const sortBy of SORT_MODES) {
        const id = `${stem}/groupBy=${groupBy},sortBy=${sortBy}`;
        const model = web("overviewModel", id, () => deriveOverviewModel(body, preferences(groupBy, sortBy)));
        cases.push({
          id,
          input,
          args: { groupBy, sortBy },
          expected: {
            groups: model.groups.map((g) => ({
              id: g.id,
              hosts: g.hosts.map((h) => ({ id: h.drilldownId, services: h.services.map((s) => s.drilldownId) })),
            })),
            firing: model.firing.map((a) => a.fingerprint),
            stats,
          },
        });
      }
    }
  }
  return cases;
};

const overviewEffectiveStatusArea: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const entry of await ctx.fixtures(PARITY_OPERATIONS.overview)) {
    const { stem, input, body } = namedFixture<OverviewSnapshotV2>(entry);
    const expected: Record<string, string> = {};
    const put = (id: string, evidence: TargetStatusEvidence): void => {
      if (Object.hasOwn(expected, id)) throw new MonitoringParityError(`overviewEffectiveStatus/${stem}: duplicate drilldown id ${id}`);
      expected[id] = web("overviewEffectiveStatus", stem, () => overviewEffectiveStatus(evidence));
    };
    for (const host of body.hosts) {
      put(host.drilldownId, host.rollupEvidence);
      for (const service of host.services) put(service.drilldownId, service.statusEvidence);
    }
    cases.push({ id: stem, input, args: {}, expected });
  }
  for (const status of [...TARGET_STATUSES, "degraded"]) {
    for (const state of [...AVAILABILITY_STATES, "lost"]) {
      const evidence = { status, availability: syntheticAvailability(state) } as TargetStatusEvidence;
      cases.push({
        id: `synthetic/status=${status},state=${state}`,
        input: { kind: "inline", operation: null, value: toJson(evidence) },
        args: {},
        expected: { status: overviewEffectiveStatus(evidence) },
      });
    }
  }
  return cases;
};

const clock: AreaBuilder = async () => {
  const cases: ParityCase[] = [];
  const nowMs = Date.parse(CLOCK_NOW);
  for (const timezone of CLOCK_ZONES) {
    for (const tzFallback of [false, true]) {
      const c = createEstateClock({ name: "", timezone, tzFallback });
      for (const instant of CLOCK_INSTANTS) {
        cases.push({
          id: `synthetic/zone=${timezone === "" ? "(empty)" : timezone},fallback=${tzFallback},at=${instant}`,
          input: { kind: "none" },
          args: { timezone, tzFallback, instant, now: CLOCK_NOW },
          expected: { format: c.format(instant), relative: c.relative(instant, nowMs), tzFallback: c.tzFallback, zone: c.timezone },
        });
      }
    }
  }
  const utc = createEstateClock({ name: "", timezone: "UTC", tzFallback: false });
  const deltas = [...new Set(CLOCK_RELATIVE_OFFSETS.flatMap((o) => [-o, o]))].sort((a, b) => a - b);
  for (const delta of deltas) {
    const instant = ISO(nowMs + delta * 1000);
    cases.push({
      id: `synthetic/relative/delta=${delta}`,
      input: { kind: "none" },
      args: { timezone: "UTC", tzFallback: false, instant, now: CLOCK_NOW },
      expected: { format: utc.format(instant), relative: utc.relative(instant, nowMs), tzFallback: utc.tzFallback, zone: utc.timezone },
    });
  }
  return cases;
};

const collator: AreaBuilder = async () =>
  COLLATOR_PAIRS.map(([a, b]) => {
    // The web's overview text order: the numeric, base-sensitivity collator, then code units.
    const order = Math.sign(OVERVIEW_COLLATOR.compare(a, b) || compareCodeUnits(a, b));
    return { id: `synthetic/${a}|${b}`, input: { kind: "none" }, args: { a, b }, expected: { order: order === 0 ? 0 : order } };
  });

const chartValue: AreaBuilder = async () => {
  const cases: ParityCase[] = [];
  for (const unit of CHART_UNITS) {
    for (const value of CHART_VALUES) {
      const v = value === "NaN" ? Number.NaN : value;
      cases.push({
        id: `synthetic/unit=${unit},value=${value}`,
        input: { kind: "inline", operation: null, value: { unit, value } },
        args: {},
        expected: { text: formatChartValue(v, unit) },
      });
    }
  }
  return cases;
};

// ---------------------------------------------------------------------------------------------
// Estate area builders
// ---------------------------------------------------------------------------------------------

async function estateInputs(ctx: BuildContext): Promise<NamedInput<EstatePayload>[]> {
  return (await ctx.fixtures(PARITY_OPERATIONS.estate)).map((e) => namedFixture<EstatePayload>(e));
}

/** The final path component of a provenance file, or null when there is none. */
function basename(file: string): string | null {
  const name = file.split("/").pop() ?? "";
  return name === "" ? null : name;
}

const estateSearch: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await estateInputs(ctx)) {
    const model = body.estate;
    const provenance = model.hosts[0]?.provenance.file;
    const queries = [...new Set(["", "web", "WEB", "managed-linux", ...(provenance === undefined ? [] : [basename(provenance) ?? ""]), "zzz-no-match"])];
    for (const query of queries) {
      const id = `${stem}/query=${query === "" ? "(empty)" : query}`;
      const filtered = web("estateSearch", id, () => filterEstate(model, query));
      // `matchedSelf`: the host passes the web filter on its own fields, without the help of a service.
      const matchedSelf = (h: (typeof model.hosts)[number]): boolean =>
        filterEstate({ ...model, hosts: [h], services: [] }, query).hosts.length > 0;
      cases.push({
        id,
        input,
        args: { query },
        expected: {
          isFiltered: filtered.isFiltered,
          hosts: filtered.hosts.map((h) => ({
            id: h.drilldownId,
            matchedSelf: matchedSelf(h),
            services: filtered.services.filter((s) => s.host === h.name).map((s) => s.drilldownId),
          })),
          services: filtered.services.map((s) => s.drilldownId),
        },
      });
    }
  }
  return cases;
};

function rowDepth(row: TreeRow): number {
  return row.kind === "host" ? 1 : row.kind === "service" ? 2 : 0;
}

const inventory: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await estateInputs(ctx)) {
    const { hosts, services } = body.estate;
    // As the inventory tab renders it: every group and host expanded, no search.
    const rows = web("inventory", stem, () =>
      buildTreeRows({
        hosts,
        services,
        expandedGroups: new Set(CLASS_GROUPS.map((g) => g.class)),
        expandedHosts: new Set(hosts.map((h) => h.drilldownId)),
        matchedIds: null,
      }),
    );
    const coverage: Record<string, string> = {};
    const serviceCoverage: Record<string, string> = {};
    const index = body.coverage.value === null ? null : buildCoverageIndex(body.coverage.value);
    for (const h of hosts) {
      if (!Object.hasOwn(coverage, h.drilldownId)) coverage[h.drilldownId] = classifyHostCoverage(h, body.coverage);
    }
    for (const s of services) {
      if (!Object.hasOwn(serviceCoverage, s.drilldownId)) {
        serviceCoverage[s.drilldownId] = classifyIn(index, "service", `${s.host}/${s.name}`);
      }
    }
    cases.push({
      id: stem,
      input,
      args: { query: "" },
      expected: { rows: rows.map((r) => ({ id: r.id, kind: r.kind, depth: rowDepth(r) })), coverage, serviceCoverage },
    });
  }
  return cases;
};

const coverageArea: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await estateInputs(ctx)) {
    const art = body.coverage.value;
    const rationales: Record<string, string> = {};
    for (const entry of art?.suppressed ?? []) {
      const key = `${entry.kind}|${entry.name}`;
      if (!Object.hasOwn(rationales, key)) rationales[key] = web("coverage", stem, () => rationaleText(entry));
    }
    const classTotals =
      art === null
        ? null
        : web("coverage", stem, () => aggregateClassTotals(art)).map((t) => ({
            class: t.collectionClass,
            covered: t.covered,
            gaps: t.gaps,
            suppressed: t.suppressed,
          }));
    cases.push({ id: stem, input, args: {}, expected: { classTotals, rationales } });
  }
  return cases;
};

const estateEffectiveStatusArea: AreaBuilder = async () =>
  TARGET_STATUSES.flatMap((base) =>
    [false, true].map((stale) => ({
      id: `synthetic/base=${base},stale=${stale}`,
      input: { kind: "none" } as const,
      args: { base, stale },
      expected: { status: estateEffectiveStatus(base as TargetStatus, stale) },
    })),
  );

function findingId(f: Finding): JsonObject {
  return { code: f.code, file: f.file, path: f.path };
}

const findings: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await estateInputs(ctx)) {
    const all = body.findings.value?.findings ?? [];
    cases.push({ id: `${stem}/bucketed`, input, args: {}, expected: { bucketed: bucketBySeverity(all).map(findingId) } });
    const firstCode = distinctCodes(bucketBySeverity(all))[0];
    // Each filter is a set of severities and codes, OR'd within an axis and AND'd across; the web's
    // single-valued filter is applied once per severity value and the matches merged in wire order.
    const filters: { severity: string[]; code: string[] }[] = [
      { severity: [], code: [] },
      { severity: ["error"], code: [] },
      { severity: ["warning"], code: [] },
      { severity: ["info"], code: [] },
      { severity: ["error", "warning"], code: [] },
      ...(firstCode === undefined ? [] : [{ severity: [], code: [firstCode] }, { severity: ["warning"], code: [firstCode] }]),
    ];
    for (const filter of filters) {
      const sevs = filter.severity.length === 0 ? [""] : filter.severity;
      const code = filter.code[0] ?? "";
      const passes = (f: Finding): boolean =>
        sevs.some((sev) => filterFindings([f], { tab: "findings", q: "", sev, code }).length > 0);
      const filtered = bucketBySeverity(all.filter(passes));
      const label = (xs: string[]): string => (xs.length === 0 ? "any" : xs.join(","));
      cases.push({
        id: `${stem}/filter/severity=${label(filter.severity)}&code=${label(filter.code)}`,
        input,
        args: { filter },
        expected: { filtered: filtered.map(findingId) },
      });
    }
  }
  return cases;
};

// ---------------------------------------------------------------------------------------------
// Timeline area builders
// ---------------------------------------------------------------------------------------------

function refInput(entry: { readonly ref: FixtureRef }): FixtureRef {
  return { operation: entry.ref.operation, scenario: entry.ref.scenario, path: entry.ref.path };
}

/** The web lane tree projected. `status` is the overview effective status of the node's evidence and
 *  `ranges` the index's advertised ranges for the target, so the app's lane node can be compared whole. */
function projectLaneTree(tree: LaneTree, snapshot: OverviewSnapshotV2, index: TimelinePayload | null): JsonObject {
  const evidence = new Map<string, TargetStatusEvidence>();
  for (const host of snapshot.hosts) {
    const hk = `host:${host.drilldownId}`;
    if (!evidence.has(hk)) evidence.set(hk, host.rollupEvidence);
    for (const service of host.services) {
      const sk = `service:${service.drilldownId}`;
      if (!evidence.has(sk)) evidence.set(sk, service.statusEvidence);
    }
  }
  const ranges = new Map<string, readonly string[]>();
  for (const t of index?.targets ?? []) {
    const k = targetKey(t.target);
    if (!ranges.has(k)) ranges.set(k, t.ranges);
  }
  const node = (n: LaneNode): JsonObject => {
    const key = targetKey(n.target);
    const ev = evidence.get(key);
    return {
      key,
      label: n.label,
      name: n.name,
      hostName: n.hostName,
      status: ev === undefined ? "unknown" : overviewEffectiveStatus(ev),
      suppressed: n.suppressed === true,
      queryIds: [...n.queryIds],
      ranges: [...(ranges.get(key) ?? [])],
      endpoints: [...n.endpoints],
      grafanaUrl: n.grafanaUrl,
      children: n.children.map(node),
    };
  };
  return { hosts: tree.hosts.map(node), domains: tree.domains.map((d) => d.endpoint) };
}

const LANE_TREE_SCENARIOS = ["typical", "empty", "all-optional", "max-size"] as const;

const laneTree: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  const pairs: { id: string; overview: { ref: FixtureRef; body: unknown }; timeline: { ref: FixtureRef; body: unknown } | null }[] = [];
  for (const scenario of LANE_TREE_SCENARIOS) {
    pairs.push({
      id: scenario,
      overview: await ctx.fixture(PARITY_OPERATIONS.overview, scenario),
      timeline: await ctx.fixture(PARITY_OPERATIONS.timeline, scenario),
    });
  }
  pairs.push({ id: "typical/timeline=null", overview: await ctx.fixture(PARITY_OPERATIONS.overview, "typical"), timeline: null });
  for (const { id, overview, timeline } of pairs) {
    const snapshot = overview.body as OverviewSnapshotV2;
    const index = (timeline?.body ?? null) as TimelinePayload | null;
    const tree = web("laneTree", id, () => buildLaneTree(snapshot, index));
    cases.push({
      id,
      input: { kind: "fixtures", parts: { overview: refInput(overview), timeline: timeline === null ? null : refInput(timeline) } },
      args: {},
      expected: projectLaneTree(tree, snapshot, index),
    });
  }
  return cases;
};

/** One timeline-history input: the typical overview and timeline with one alert-history payload. */
interface TimelineHistoryInput {
  readonly stem: string;
  readonly input: ParityInput;
  /** Extra args the input needs (inline inputs reference their overview and timeline here). */
  readonly args: JsonObject;
  readonly history: IntervalHistoryPayload;
  readonly tree: LaneTree;
  readonly window: { readonly start: number; readonly end: number };
  /** Interval lists longer than MAX_SIZE_HEAD are truncated. */
  readonly maxSize: boolean;
}

/** `[fetchedAt − RANGE_MS[range], fetchedAt]` in epoch seconds. */
function historyWindow(where: string, history: IntervalHistoryPayload): { start: number; end: number } {
  const end = Date.parse(history.fetchedAt);
  const span = RANGE_MS[history.range] as number | undefined;
  if (Number.isNaN(end) || span === undefined) throw new MonitoringParityError(`${where}: no window for the history payload`);
  return { start: (end - span) / 1000, end: end / 1000 };
}

/** The typical alert history with its first lane's severity replaced by `severity`. */
function severityVariantHistory(typical: IntervalHistoryPayload, severity: string): IntervalHistoryPayload {
  const copy = cloneJson(typical);
  if (copy.lanes.length === 0) throw new MonitoringParityError("GET /api/history/alerts: typical fixture has no lanes");
  const lanes = copy.lanes.map((l, i) => (i === 0 ? { ...l, severity: severity as AlertHistoryLane["severity"] } : l));
  return { ...copy, lanes };
}

async function timelineHistoryInputs(ctx: BuildContext, variants: boolean): Promise<TimelineHistoryInput[]> {
  const overview = await ctx.fixture(PARITY_OPERATIONS.overview, "typical");
  const timeline = await ctx.fixture(PARITY_OPERATIONS.timeline, "typical");
  const tree = buildLaneTree(overview.body as OverviewSnapshotV2, timeline.body as TimelinePayload);
  const out: TimelineHistoryInput[] = [];
  for (const entry of await ctx.fixtures(PARITY_OPERATIONS.historyAlerts)) {
    const history = entry.body as IntervalHistoryPayload;
    out.push({
      stem: entry.ref.scenario,
      input: { kind: "fixtures", parts: { overview: refInput(overview), timeline: refInput(timeline), history: refInput(entry) } },
      args: {},
      history,
      tree,
      window: historyWindow(entry.ref.scenario, history),
      maxSize: entry.ref.scenario.startsWith("max-size"),
    });
  }
  if (variants) {
    const typical = (await ctx.fixture(PARITY_OPERATIONS.historyAlerts, "typical")).body as IntervalHistoryPayload;
    for (const severity of SEVERITY_VARIANTS) {
      const history = severityVariantHistory(typical, severity);
      const stem = `synthetic/severity=${encodeURIComponent(severity)}`;
      out.push({
        stem,
        // The inline value is the edited history payload; its overview and timeline are referenced in args.
        input: { kind: "inline", operation: PARITY_OPERATIONS.historyAlerts, value: toJson(history) },
        args: { severity, parts: toJson({ overview: refInput(overview), timeline: refInput(timeline) }) },
        history,
        tree,
        window: historyWindow(stem, history),
        maxSize: false,
      });
    }
  }
  return out;
}

const problemHosts: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, args, history, tree, window } of await timelineHistoryInputs(ctx, false)) {
    const problems = web("problemHosts", stem, () => problemHostKeys(tree, history.lanes, window));
    const ordered = orderHosts(tree.hosts, problems).map((h) => targetKey(h.target));
    cases.push({
      id: stem,
      input,
      args: { ...args, window: { ...window } },
      expected: { problems: [...problems].sort(compareCodeUnits), ordered },
    });
  }
  return cases;
};

function projectInterval(iv: SwimInterval): JsonObject {
  return { laneId: iv.laneId, start: iv.start, end: iv.end, unmatched: iv.unmatched };
}

function intervalList(list: readonly SwimInterval[], maxSize: boolean): JsonValue {
  if (maxSize && list.length > MAX_SIZE_HEAD) {
    return { count: list.length, head: list.slice(0, MAX_SIZE_HEAD).map(projectInterval) };
  }
  return list.map(projectInterval);
}

const severityRows: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const { stem, input, args, history, tree, window, maxSize } of await timelineHistoryInputs(ctx, true)) {
    const rows = web("severityRows", stem, () => buildSeverityRows(history, tree, window));
    cases.push({
      id: stem,
      input,
      args: { ...args, window: { ...window } },
      expected: rows.map((row) => ({
        severity: row.severity,
        // The swimlane's empty-row rule: an empty row reads ok, otherwise the row severity's status.
        rowStatus: row.ordered.length === 0 ? "ok" : SWIM_ROW_STATUS[row.severity],
        subLanes: row.subLanes.map((s) => ({ index: s.index, intervalCount: s.intervals.length, overflow: s.overflow })),
        ordered: intervalList(row.ordered, maxSize),
      })),
    });
  }
  return cases;
};

/** How many intervals of each severity-rows input the swimHref and swimText areas pin. */
const SWIM_INTERVALS_PER_INPUT = 32;

interface SwimCase {
  readonly id: string;
  readonly source: TimelineHistoryInput;
  readonly interval: SwimInterval;
}

async function swimCases(ctx: BuildContext): Promise<SwimCase[]> {
  const out: SwimCase[] = [];
  for (const source of await timelineHistoryInputs(ctx, true)) {
    const rows = buildSeverityRows(source.history, source.tree, source.window);
    const intervals = rows.flatMap((r) => r.ordered).slice(0, SWIM_INTERVALS_PER_INPUT);
    intervals.forEach((interval, i) => out.push({ id: `${source.stem}/${i}`, source, interval }));
  }
  return out;
}

function swimArgs(c: SwimCase): JsonObject {
  return { ...c.source.args, interval: toJson(c.interval) };
}

const swimHref: AreaBuilder = async (ctx) =>
  (await swimCases(ctx)).map((c) => ({
    id: c.id,
    input: c.source.input,
    args: swimArgs(c),
    expected: { laneId: c.interval.laneId, start: c.interval.start, href: swimIntervalHref(c.interval) },
  }));

/** 2026-03-01T12:00:00Z in epoch seconds. */
const TIMELINE_NOW = 1772366400;

const timelineRoutes: AreaBuilder = async () => {
  const cases: ParityCase[] = [
    { id: "keys", input: { kind: "none" }, args: {}, expected: toJson(TIMELINE_QUERY_KEYS) },
  ];
  for (const range of RANGE_IDS) {
    const seconds = RANGE_MS[range] / 1000;
    const ends: readonly (readonly [string, number | null])[] = [
      ["live", null],
      ["outside", TIMELINE_NOW - seconds - 1],
      ["boundary", TIMELINE_NOW - seconds],
      ["recent", TIMELINE_NOW - 1],
    ];
    for (const [name, end] of ends) {
      const outside = pausedWindowOutsideHistory({ range, end, zoom: null, sel: null }, TIMELINE_NOW);
      cases.push({
        id: `outside/range=${range},end=${name}`,
        input: { kind: "none" },
        args: { range, end, now: TIMELINE_NOW },
        expected: { outside },
      });
    }
  }
  return cases;
};

// ---------------------------------------------------------------------------------------------
// History area builders
// ---------------------------------------------------------------------------------------------

/** How many alerts of `alerts/typical` a max-size history input is paired with. */
const MAX_SIZE_ALERTS = 4;

const alertLanes: AreaBuilder = async (ctx) => {
  const alerts = await ctx.fixture(PARITY_OPERATIONS.alerts, "typical");
  const payload = alerts.body as AlertsPayload;
  const cases: ParityCase[] = [{ id: "rangeMs", input: { kind: "none" }, args: {}, expected: toJson(RANGE_MS) }];
  for (const entry of await ctx.fixtures(PARITY_OPERATIONS.historyAlerts)) {
    const history = entry.body as IntervalHistoryPayload;
    const subjects = entry.ref.scenario.startsWith("max-size") ? payload.alerts.slice(0, MAX_SIZE_ALERTS) : payload.alerts;
    for (const alert of subjects) {
      const id = `${entry.ref.scenario}/fp=${alert.fingerprint}`;
      const ownLaneIds = history.lanes.filter((l) => isAlertOwnLane(alert, l)).map((l) => l.id);
      const orderedLaneIds = web("alertLanes", id, () => buildLanes(history, alert)).map((l) => l.id);
      cases.push({
        id,
        input: { kind: "fixtures", parts: { alerts: refInput(alerts), history: refInput(entry) } },
        args: { fingerprint: alert.fingerprint },
        expected: { ownLaneIds, orderedLaneIds },
      });
    }
  }
  return cases;
};

const API_ERROR_CODES = (Object.keys(ERROR_MESSAGES) as ApiErrorCode[]).sort(compareCodeUnits);

const historyErrors: AreaBuilder = async () =>
  [...API_ERROR_CODES, "SOMETHING_NEW"].map((code) => {
    const webCode = historyErrorCode(code);
    return { id: `code=${code}`, input: { kind: "none" }, args: { code }, expected: { webCode, retryable: historyErrorRetryable(webCode) } };
  });

// ---------------------------------------------------------------------------------------------
// Routes and links
// ---------------------------------------------------------------------------------------------

/** Synthetic alerts-route queries (already in URL query form) and the app parameter each rejects. */
const ALERT_ROUTE_QUERIES: readonly (readonly [query: string, appRejects: string | null])[] = [
  ["sev=warning,critical", null],
  ["state=silenced", null],
  ["hs=host:web01", null],
  ["hs=host:host:web01", null],
  ["target=host:web01", null],
  ["target=web01/grafana", null],
  ["ack=acked", null],
  ["ack=bogus", "ack"],
  ["family=ungrouped&group=example", null],
  ["", null],
];

/** A query string to the router's flat query record (first occurrence wins). */
function queryRecord(query: string): Record<string, string> {
  const out: Record<string, string> = {};
  for (const [key, value] of new URLSearchParams(query)) if (!Object.hasOwn(out, key)) out[key] = value;
  return out;
}

const alertRoutes: AreaBuilder = async (ctx) => {
  const typical = await ctx.fixture(PARITY_OPERATIONS.alerts, "typical");
  const payload = typical.body as AlertsPayload;
  const input = fixtureInput(typical.ref);
  const values = facetValues(neutraliseHeartbeat(payload));
  const cases: ParityCase[] = [{ id: "keys", input: { kind: "none" }, args: {}, expected: toJson(QUERY_KEYS) }];
  for (const sel of facetSelections(values)) {
    const query = encodeTriageState({ facets: sel, selected: null });
    cases.push({ id: `encode/${selectionId(sel)}`, input, args: { selection: compactSelection(sel) }, expected: { query } });
  }
  for (const [query, appRejects] of ALERT_ROUTE_QUERIES) {
    for (const available of [null, values.hostService] as const) {
      const id = `decode/${query === "" ? "(empty)" : query}/available=${available === null ? "null" : "typical"}`;
      const decoded = web("alertRoutes", id, () =>
        decodeTriageRoute({ path: "/alerts", view: "alerts", params: {}, query: queryRecord(query) }, available),
      );
      cases.push({
        id,
        input: available === null ? { kind: "none" } : input,
        args: { query, available: available === null ? null : [...available] },
        expected: { facets: toJson(decoded.facets), selected: decoded.selected, appRejects },
      });
    }
  }
  return cases;
};

const SAFE_LINK_URLS = [
  "https://grafana.example.com/d/abc", "http://example.com", "HTTPS://EXAMPLE.COM/x", "https://user:pw@example.com/",
  "javascript:alert(1)", "data:text/html,x", "ftp://example.com/", "mailto:ops@example.com", "/relative", "https://", "",
] as const;

function hasUserinfo(raw: string): boolean {
  try {
    const url = new URL(raw);
    return url.username !== "" || url.password !== "";
  } catch {
    return false;
  }
}

const safeLinks: AreaBuilder = async () =>
  SAFE_LINK_URLS.map((raw) => {
    const grafana = safeGrafanaHref(raw);
    return {
      id: `synthetic/${raw === "" ? "(empty)" : raw}`,
      input: { kind: "none" },
      args: { url: raw },
      // The app never opens a URL with userinfo; otherwise it accepts what the web accepts.
      expected: { safeHref: safeHref(raw), safeGrafanaHref: grafana, app: !hasUserinfo(raw) && grafana !== null },
    };
  });

// ---------------------------------------------------------------------------------------------
// Wire limits and status indirections
// ---------------------------------------------------------------------------------------------

const wire: AreaBuilder = async () => {
  const limits = CONTRACT_LIMITS as unknown as Record<string, Record<string, unknown>>;
  const expected: Record<string, number> = {};
  for (const [member, [view, key]] of Object.entries(LIMIT_MAP)) {
    const value = limits[view]?.[key];
    if (typeof value !== "number") throw new MonitoringParityError(`wire: CONTRACT_LIMITS.${view}.${key} is not a number`);
    expected[member] = value;
  }
  return [{ id: "limits", input: { kind: "none" }, args: {}, expected }];
};

const indirections: AreaBuilder = async () =>
  (
    [
      ["COVERAGE_STATUS", COVERAGE_STATUS],
      ["DIFF_STATUS", DIFF_STATUS],
      ["SWIM_ROW_STATUS", SWIM_ROW_STATUS],
    ] as const
  ).map(([id, map]) => ({ id, input: { kind: "none" }, args: {}, expected: toJson(map) }));

/** The core area table. Keys are exactly `CoreArea` (a typecheck error otherwise). */
export const CORE_AREAS: { readonly [A in CoreArea]: AreaBuilder } = {
  routingTaxonomy,
  firingRows: firingRowsArea,
  facets,
  related,
  alertLanes,
  silences: silencesArea,
  alertRows,
  alertRoutes,
  safeLinks,
  overviewModel,
  overviewEffectiveStatus: overviewEffectiveStatusArea,
  estateSearch,
  inventory,
  coverage: coverageArea,
  estateEffectiveStatus: estateEffectiveStatusArea,
  findings,
  laneTree,
  problemHosts,
  severityRows,
  swimHref,
  timelineRoutes,
  clock,
  collator,
  historyErrors,
  chartValue,
  indirections,
  wire,
};

// ---------------------------------------------------------------------------------------------
// Copy area builders
// ---------------------------------------------------------------------------------------------

async function typicalClock(ctx: BuildContext): Promise<{ timezone: string; tzFallback: boolean }> {
  const typical = (await ctx.fixture(PARITY_OPERATIONS.overview, "typical")).body as OverviewSnapshotV2;
  return { timezone: typical.estate.timezone, tzFallback: typical.estate.tzFallback };
}

function text(id: string, value: string, args: JsonObject = {}): ParityCase {
  return { id, input: { kind: "none" }, args, expected: { text: value } };
}

const copyArea: AreaBuilder = async (ctx) => {
  const zone = await typicalClock(ctx);
  const c = createEstateClock({ name: "", ...zone });
  const fallback = createEstateClock({ name: "", timezone: "UTC", tzFallback: true });
  const at = "2026-03-01T12:00:00Z";
  const time = c.format(at);
  const fallbackTime = fallback.format(at);
  const alertmanager = sourceStatusViews({ alertmanager: syntheticAvailability("stale", at), vmalert: syntheticAvailability("current") } as AlertsPayload);
  const cases: ParityCase[] = [
    text("NO_FIRING_ALERTS_TEXT", NO_FIRING_ALERTS_TEXT),
    text("ALERT_STATE_STALE_TEXT", ALERT_STATE_STALE_TEXT),
    text("TZ_FALLBACK_MARKER", TZ_FALLBACK_MARKER),
    text("COVERAGE_UNAVAILABLE_MESSAGE", COVERAGE_UNAVAILABLE_MESSAGE),
    text("UNNAMED_ALERT", UNNAMED_ALERT),
    text("STAT_UNAVAILABLE_TEXT", STAT_UNAVAILABLE_TEXT),
    text("LAST_GOOD_UNAVAILABLE_TEXT", LAST_GOOD_UNAVAILABLE_TEXT),
    text("NO_RATIONALE", NO_RATIONALE),
    text("NO_TARGET_ALERTS_TEXT", NO_TARGET_ALERTS_TEXT),
    text("NO_HOSTS_TITLE", NO_HOSTS_TITLE),
    text("HISTORY_UNAVAILABLE_MESSAGE", HISTORY_UNAVAILABLE_MESSAGE),
    ...AVAILABILITY_STATES.map((state) => text(`AVAILABILITY_LABEL/${state}`, AVAILABILITY_LABEL[state], { state })),
    text("lastGoodLabel/at", lastGoodLabel(c, at), { time }),
    text("lastGoodLabel/unavailable", lastGoodLabel(c, null)),
    text("evidenceQualifier/stale", evidenceQualifier(c, syntheticAvailability("stale", at)), { lastGood: lastGoodLabel(c, at) }),
    text("evidenceQualifier/notCurrent", evidenceQualifier(c, syntheticAvailability("unavailable", at)), {
      lastGood: lastGoodLabel(c, at),
    }),
    ...HISTORY_ERROR_CODES.map((code) => text(`historyErrorMessage/${code}`, historyErrorMessage(code), { code })),
    ...BUNDLE_ERROR_CODES.map((code) => text(`ERROR_MESSAGES/${code}`, ERROR_MESSAGES[code], { kind: code })),
    ...AVAILABILITY_STATES.map((state) => {
      const view = { label: "Alertmanager", availability: syntheticAvailability(state, at) };
      return text(`sourceStatusHeadline/${state}`, sourceStatusHeadline(view, c), { label: view.label, time });
    }),
    text("formatLastGood/timeUnknown", formatLastGood(null, c)),
    text("formatLastGood/fallback", formatLastGood(at, fallback), { time: fallbackTime }),
    ...alertmanager.map((view, i) => text(`sourceStatusViews/${i}`, view.label)),
    ...RANGE_IDS.map((range) => text(`pausedWindowOutOfHistoryText/${range}`, pausedWindowOutOfHistoryText(range), { range })),
    {
      id: "MAX_COLLAPSED_GROUP_IDS",
      input: { kind: "none" },
      args: {},
      expected: { value: MAX_COLLAPSED_GROUP_IDS },
    },
    { id: "MAX_PREFERENCE_ID_LENGTH", input: { kind: "none" }, args: {}, expected: { value: MAX_PREFERENCE_ID_LENGTH } },
  ];
  // One template output of each a11y producer, on the typical overview's first host and service.
  const typical = (await ctx.fixture(PARITY_OPERATIONS.overview, "typical")).body as OverviewSnapshotV2;
  const host = typical.hosts[0];
  const service = typical.hosts.flatMap((h) => h.services)[0];
  if (host !== undefined) {
    cases.push(text("cellLabel/typical", cellLabel(host), { drilldownId: host.drilldownId }));
    cases.push({
      id: "rollupReason/typical",
      input: { kind: "none" },
      args: { drilldownId: host.drilldownId },
      expected: { text: rollupReason(host) },
    });
  }
  if (service !== undefined) cases.push(text("serviceLabel/typical", serviceLabel(service), { drilldownId: service.drilldownId }));
  // One unmatched interval; the full swimlane text set is its own area.
  const interval = {
    laneId: `sha256:${"0".repeat(64)}`,
    alertname: "HostDown",
    severity: "critical",
    target: null,
    unmatched: true,
    start: 1772366400,
    end: 1772370000,
  } as Parameters<typeof swimIntervalText>[0];
  const utc = createEstateClock({ name: "", timezone: "UTC", tzFallback: false });
  cases.push({
    id: "swimIntervalText/unmatched",
    input: { kind: "inline", operation: null, value: toJson(interval) },
    args: { timezone: "UTC", tzFallback: false },
    expected: { text: swimIntervalText(interval, null, utc) },
  });
  return cases;
};

const sourceHeadlines: AreaBuilder = async (ctx) => {
  const zone = await typicalClock(ctx);
  const c = createEstateClock({ name: "", ...zone });
  const cases: ParityCase[] = [];
  for (const { stem, input, body } of await alertsInputs(ctx)) {
    // An unknown wire availability state falls through the web's switch and renders no headline: pinned as null.
    const headlines = web("sourceHeadlines", stem, () =>
      sourceStatusViews(body).map((v) => (sourceStatusHeadline(v, c) as string | undefined) ?? null),
    );
    cases.push({ id: stem, input, args: { ...zone }, expected: { headlines } });
  }
  for (const state of AVAILABILITY_STATES) {
    for (const lastGoodAt of [null, "2026-03-01T12:00:00Z", "not-a-time"]) {
      for (const tzFallback of [false, true]) {
        const synthetic = createEstateClock({ name: "", timezone: zone.timezone, tzFallback });
        const view = { label: "Alertmanager", availability: syntheticAvailability(state, lastGoodAt) };
        cases.push({
          id: `synthetic/state=${state},lastGoodAt=${lastGoodAt ?? "null"},fallback=${tzFallback}`,
          input: { kind: "inline", operation: null, value: toJson(view) },
          args: { timezone: zone.timezone, tzFallback },
          expected: { headlines: [sourceStatusHeadline(view, synthetic)] },
        });
      }
    }
  }
  return cases;
};

const historyMessages: AreaBuilder = async () => [
  ...HISTORY_ERROR_CODES.map((code) => text(`historyError/${code}`, historyErrorMessage(code), { code })),
  ...BUNDLE_ERROR_CODES.map((code) => text(`bundleError/${code}`, ERROR_MESSAGES[code], { kind: code })),
];

const availabilityLabels: AreaBuilder = async () =>
  AVAILABILITY_STATES.map((state) => text(state, AVAILABILITY_LABEL[state], { state }));

const a11yLabels: AreaBuilder = async (ctx) => {
  const cases: ParityCase[] = [];
  for (const entry of await ctx.fixtures(PARITY_OPERATIONS.overview)) {
    const { stem, input, body } = namedFixture<OverviewSnapshotV2>(entry);
    const hosts: Record<string, JsonObject> = {};
    const services: Record<string, string> = {};
    for (const host of body.hosts) {
      hosts[host.drilldownId] = web("a11yLabels", stem, () => ({ cell: cellLabel(host), rollupReason: rollupReason(host) }));
      for (const service of host.services) services[service.drilldownId] = web("a11yLabels", stem, () => serviceLabel(service));
    }
    cases.push({ id: stem, input, args: {}, expected: { hosts, services } });
  }
  return cases;
};

const timelineText: AreaBuilder = async () =>
  RANGE_IDS.map((range) => text(range, pausedWindowOutOfHistoryText(range), { range }));

const overviewPreferences: AreaBuilder = async (ctx) => {
  const { ref, body } = await ctx.fixture(PARITY_OPERATIONS.overview, "typical");
  const snapshot = body as OverviewSnapshotV2;
  const input = fixtureInput(ref);
  const { groupBy, sortBy } = DEFAULT_OVERVIEW_PREFERENCES;
  const model = deriveOverviewModel(snapshot, preferences(groupBy, sortBy));
  const ids = model.groups.map((g) => g.id);
  const first = ids[0] ?? "class:none";
  const variants: readonly (readonly [string, readonly string[]])[] = [
    ["present", ids.slice(0, 2)],
    ["absent", ["class:absent-group"]],
    ["duplicated", [first, first]],
    ["overLength", [first, "x".repeat(MAX_PREFERENCE_ID_LENGTH + 1)]],
    ["tooMany", [first, ...Array.from({ length: MAX_COLLAPSED_GROUP_IDS }, (_, i) => `class:extra-${i}`)]],
  ];
  const cases: ParityCase[] = [
    {
      id: "limits",
      input: { kind: "none" },
      args: {},
      expected: { maxCollapsedIds: MAX_COLLAPSED_GROUP_IDS, maxIdLength: MAX_PREFERENCE_ID_LENGTH },
    },
  ];
  for (const [name, collapsed] of variants) {
    const reconciled = web("overviewPreferences", name, () =>
      reconcileOverviewPreferences(preferences(groupBy, sortBy, collapsed), model),
    );
    cases.push({
      id: `reconcile/${name}`,
      input,
      args: { groupBy, sortBy, collapsed: [...collapsed] },
      expected: { collapsed: [...reconciled.collapsedGroupIds] },
    });
  }
  return cases;
};

const swimText: AreaBuilder = async (ctx) => {
  const zone = await typicalClock(ctx);
  const c = createEstateClock({ name: "", ...zone });
  return (await swimCases(ctx)).map((s) => ({
    id: s.id,
    input: s.source.input,
    args: { ...swimArgs(s), ...zone },
    expected: { text: swimIntervalText(s.interval, s.source.tree, c) },
  }));
};

/** The copy area table. Keys are exactly `CopyArea` (a typecheck error otherwise). */
export const COPY_AREAS: { readonly [A in CopyArea]: AreaBuilder } = {
  copy: copyArea,
  sourceHeadlines,
  historyMessages,
  availabilityLabels,
  a11yLabels,
  swimText,
  timelineText,
  overviewPreferences,
};

// ---------------------------------------------------------------------------------------------
// Build, render, CLI
// ---------------------------------------------------------------------------------------------

async function buildCases<A extends string>(
  ctx: BuildContext,
  areas: { readonly [K in A]: AreaBuilder },
): Promise<{ [K in A]: readonly ParityCase[] }> {
  const out = {} as { [K in A]: readonly ParityCase[] };
  for (const area of (Object.keys(areas) as A[]).sort(compareCodeUnits)) {
    const cases = await areas[area](ctx);
    const ids = new Set<string>();
    for (const c of cases) {
      if (ids.has(c.id)) throw new MonitoringParityError(`${area}: duplicate id ${c.id}`);
      ids.add(c.id);
      assertJsonSafe(c.expected, `${area}/${c.id}`);
      assertJsonSafe(c.args, `${area}/${c.id}`);
      assertJsonSafe(c.input, `${area}/${c.id}`);
    }
    out[area] = cases;
  }
  return out;
}

/** Runs every builder, checks ids are unique per area and values are JSON-safe. */
export async function buildParity(
  repoRoot: string = REPO_ROOT,
): Promise<{ readonly core: ParityDocument<CoreArea>; readonly copy: ParityDocument<CopyArea> }> {
  // The web formats through Intl with the default locale; the pin is defined for en-US only.
  const locale = new Intl.DateTimeFormat().resolvedOptions().locale;
  if (locale !== "en-US") throw new MonitoringParityError(`default Intl locale is ${locale}, not en-US`);
  const index = await loadIndex(repoRoot);
  for (const operation of Object.values(PARITY_OPERATIONS)) {
    const scenarios = new Set(parityFixtures(index.fixtures, operation).map((e) => e.scenario));
    for (const scenario of REQUIRED_SCENARIOS) {
      if (!scenarios.has(scenario)) throw new MonitoringParityError(`${operation}: no ${scenario} fixture`);
    }
  }
  const ctx = createContext(repoRoot, index.fixtures);
  return {
    core: {
      formatVersion: FORMAT_VERSION,
      contract: index.contract,
      differences: APP_DIFFERENCES,
      cases: await buildCases<CoreArea>(ctx, CORE_AREAS),
    },
    copy: {
      formatVersion: FORMAT_VERSION,
      contract: index.contract,
      differences: [],
      cases: await buildCases<CopyArea>(ctx, COPY_AREAS),
    },
  };
}

/** Exact committed bytes: recursively sorted keys, 2-space indent, one trailing newline. Throws
 *  `MonitoringParityError` above `MAX_OUTPUT_BYTES`. */
export function renderParity(doc: ParityDocument<string>, file = "parity file"): string {
  const rendered = `${JSON.stringify(sortKeys(doc), null, 2)}\n`;
  const bytes = Buffer.byteLength(rendered, "utf8");
  if (bytes > MAX_OUTPUT_BYTES) throw new MonitoringParityError(`${file}: ${bytes} bytes exceeds 8 MiB`);
  return rendered;
}

/** CLI entry. `repoRoot` is a test seam. */
export async function main(argv: readonly string[], repoRoot: string = REPO_ROOT): Promise<number> {
  const check = argv.includes("--check");
  if (argv.some((arg) => arg !== "--check")) {
    console.error("usage: bun run ios:monitoring-parity [--check]");
    return 2;
  }
  try {
    const { core, copy } = await buildParity(repoRoot);
    const outputs = [
      [OUTPUT_PATHS.core, renderParity(core, OUTPUT_PATHS.core)],
      [OUTPUT_PATHS.copy, renderParity(copy, OUTPUT_PATHS.copy)],
    ] as const;
    if (check) {
      let drift = false;
      for (const [path, rendered] of outputs) {
        if ((await readCommitted(resolve(repoRoot, path))) !== rendered) drift = true;
      }
      if (!drift) return 0;
      console.error(DRIFT_MESSAGE);
      return 1;
    }
    for (const [path, rendered] of outputs) {
      const full = resolve(repoRoot, path);
      await mkdir(dirname(full), { recursive: true });
      await writeFile(full, rendered, "utf8");
      console.log(`wrote ${path}`);
    }
    return 0;
  } catch (error) {
    console.error(`monitoring-parity: ${error instanceof Error ? error.message : String(error)}`);
    return 3;
  }
}

if (import.meta.main) process.exit(await main(process.argv.slice(2)));
