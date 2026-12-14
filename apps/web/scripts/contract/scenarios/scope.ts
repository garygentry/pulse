// The default-silence-scope parity fixture. Each case's `expected` is the server's own `defaultSilenceScope` output, so
// a client copy of the rule is tested against the TS behaviour rather than a restatement of it.

import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import type { SilenceMatcherInput } from "@pulse/web-data/wire";

import { defaultSilenceScope } from "../../../src/server/mutations/scope.js";
import { ContractToolError } from "../errors.js";
import { jsonFixture, PLACEHOLDER, utf8OfBytes } from "./common.js";
import type { ScenarioModule } from "./index.js";

/** One parity case. */
export interface ScopeParityCase {
  /** Case slug. */
  readonly name: string;
  /** Alert labels. */
  readonly labels: Readonly<Record<string, string>>;
  /** `defaultSilenceScope(labels)`; null when there is no non-empty alertname. */
  readonly expected: readonly SilenceMatcherInput[] | null;
}

/** Body of `scope/default-scope.json`. */
export interface ScopeParityFixture {
  /** Every case, in table order. */
  readonly cases: readonly ScopeParityCase[];
}

const ALERT = "ExampleHostDown";
const HOST = PLACEHOLDER.hostName(1);
const SERVICE = "example-service";
/** Thirty labels besides alertname, so the fallback scope is capped. */
const LABEL_COUNT_OVER_CAP = 30;
/** A label value longer than any matcher-value bound, kept unfiltered by the default scope. */
const LONG_VALUE_BYTES = 300;

/** The case table: names and labels only; `expected` is computed. */
function caseLabels(): readonly (readonly [string, Readonly<Record<string, string>>])[] {
  const many: Record<string, string> = { alertname: ALERT };
  for (let i = 1; i <= LABEL_COUNT_OVER_CAP; i += 1) many[`label_${String(i).padStart(2, "0")}`] = `value-${i}`;
  return [
    ["host-only", { alertname: ALERT, host: HOST, severity: "critical" }],
    ["host-and-service", { alertname: ALERT, host: HOST, service: SERVICE, severity: "critical" }],
    ["host-empty-service", { alertname: ALERT, host: HOST, service: "" }],
    ["empty-host-falls-back", { alertname: ALERT, host: "", service: SERVICE, severity: "warning" }],
    ["no-host-all-labels", { alertname: ALERT, service: SERVICE, job: "example-job", severity: "warning" }],
    // Code-unit order ("Zeta" < "_x" < "alpha") differs from a locale-aware order ("_x", "alpha", "Zeta").
    ["all-labels-ordering", { alpha: "a", alertname: ALERT, _x: "x", Zeta: "z" }],
    ["no-alertname", { host: HOST, service: SERVICE }],
    ["empty-alertname", { alertname: "", host: HOST }],
    ["cap-at-24", many],
    ["unbounded-value-kept", { alertname: ALERT, detail: utf8OfBytes(LONG_VALUE_BYTES) }],
  ];
}

/** Every case with its computed `expected`, checked against the properties each case name promises. */
export function scopeParityCases(): readonly ScopeParityCase[] {
  return caseLabels().map(([name, labels]) => {
    const expected = defaultSilenceScope(labels);
    const fail = (why: string): never => {
      throw new ContractToolError("SCENARIO_INVALID", `scope/default-scope#${name}`, why);
    };
    const isNullCase = name === "no-alertname" || name === "empty-alertname";
    if ((expected === null) !== isNullCase) fail(isNullCase ? "expected no scope" : "expected a scope");
    if (name === "cap-at-24" && expected?.length !== CONTRACT_LIMITS.mutation.matchersMax) {
      fail(`expected ${CONTRACT_LIMITS.mutation.matchersMax} matchers`);
    }
    if (name === "unbounded-value-kept" && !expected?.some((m) => m.name === "detail")) fail("expected the long value kept");
    return { name, labels, expected: expected === null ? null : expected.map((m) => ({ ...m })) };
  });
}

export const scopeScenarios: ScenarioModule = {
  group: "scope",
  operation: "default-silence-scope",
  async build() {
    const body: ScopeParityFixture = { cases: scopeParityCases() };
    return [jsonFixture(this, "default-scope", "parity", null, body)];
  },
};
