// silence-scope.test.ts — defaultSilenceScope (host rule, all-labels fallback, cap) and scopeWithinBounds,
// including agreement with createSilenceBodySchema over a table of scopes.

import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { CONTRACT_LIMITS } from "@pulse/web-data/contract";
import type { SilenceMatcherInput } from "@pulse/web-data/wire";
import { createSilenceBodySchema } from "../src/server/mutations/handlers/silences.js";
import { defaultSilenceScope, scopeWithinBounds } from "../src/server/mutations/scope.js";

const m = (name: string, value: string): SilenceMatcherInput => ({ name, value });

describe("defaultSilenceScope", () => {
  test("host rule: alertname + host", () => {
    expect(defaultSilenceScope({ alertname: "ExampleHostDown", host: "host-01.example.com", severity: "critical" }))
      .toEqual([m("alertname", "ExampleHostDown"), m("host", "host-01.example.com")]);
  });

  test("host + service", () => {
    expect(
      defaultSilenceScope({ severity: "warning", service: "example-service", host: "host-01.example.com", alertname: "A" }),
    ).toEqual([m("alertname", "A"), m("host", "host-01.example.com"), m("service", "example-service")]);
  });

  test("empty service is omitted", () => {
    expect(defaultSilenceScope({ alertname: "A", host: "host-01.example.com", service: "" }))
      .toEqual([m("alertname", "A"), m("host", "host-01.example.com")]);
  });

  test("empty host falls back to all labels", () => {
    expect(defaultSilenceScope({ host: "", alertname: "A", service: "example-service", severity: "critical" }))
      .toEqual([m("alertname", "A"), m("host", ""), m("service", "example-service"), m("severity", "critical")]);
  });

  test("all-labels order is JS code-unit order", () => {
    const scope = defaultSilenceScope({ alpha: "1", _x: "2", Zeta: "3", alertname: "A", beta: "4", Alpha: "5" });
    expect(scope?.map((s) => s.name)).toEqual(["alertname", "Alpha", "Zeta", "_x", "alpha", "beta"]);
  });

  test("30 labels without host → 24 matchers, alertname first", () => {
    const labels: Record<string, string> = { alertname: "A" };
    for (let i = 0; i < 30; i++) labels[`label_${String(i).padStart(2, "0")}`] = `v${i}`;
    const scope = defaultSilenceScope(labels);
    expect(scope).toHaveLength(CONTRACT_LIMITS.mutation.matchersMax);
    expect(scope).toHaveLength(24);
    expect(scope?.[0]).toEqual(m("alertname", "A"));
    expect(scope?.[1]?.name).toBe("label_00");
    expect(scope?.[23]?.name).toBe("label_22");
  });

  test("missing or empty alertname → null", () => {
    expect(defaultSilenceScope({ host: "host-01.example.com" })).toBeNull();
    expect(defaultSilenceScope({ alertname: "", host: "host-01.example.com" })).toBeNull();
    expect(defaultSilenceScope({})).toBeNull();
  });

  test("inherited alertname is ignored (own labels only)", () => {
    const labels = Object.create({ alertname: "Inherited" }) as Record<string, string>;
    labels["host"] = "host-01.example.com";
    expect(defaultSilenceScope(labels)).toBeNull();
  });

  test("a 300-byte value is returned unfiltered", () => {
    const big = "v".repeat(300);
    expect(defaultSilenceScope({ alertname: "A", host: big })).toEqual([m("alertname", "A"), m("host", big)]);
    expect(defaultSilenceScope({ alertname: "A", target: big })).toEqual([m("alertname", "A"), m("target", big)]);
  });

  test("output and matchers are frozen; result is deterministic", () => {
    const labels = { alertname: "A", b: "1", a: "2" };
    const scope = defaultSilenceScope(labels);
    expect(Object.isFrozen(scope)).toBe(true);
    for (const s of scope ?? []) expect(Object.isFrozen(s)).toBe(true);
    expect(defaultSilenceScope(labels)).toEqual(scope);
  });
});

const NAME_128 = "n".repeat(128);
const NAME_129 = "n".repeat(129);
const VALUE_256 = "é".repeat(128); // 256 UTF-8 bytes
const VALUE_257 = "v".repeat(257);

/** Scopes paired with whether the server must accept them. */
const TABLE: readonly (readonly [string, readonly SilenceMatcherInput[], boolean])[] = [
  ["minimal", [m("alertname", "A")], true],
  ["host + service", [m("alertname", "A"), m("host", "host-01.example.com"), m("service", "example-service")], true],
  ["128-byte name", [m("alertname", "A"), m(NAME_128, "x")], true],
  ["256-byte value", [m("alertname", "A"), m("host", VALUE_256)], true],
  ["24 matchers", [m("alertname", "A"), ...Array.from({ length: 23 }, (_, i) => m(`l${i}`, "x"))], true],
  ["bad label name", [m("alertname", "A"), m("bad-name", "x")], false],
  ["leading digit name", [m("alertname", "A"), m("1abc", "x")], false],
  ["non-ASCII name", [m("alertname", "A"), m("nämé", "x")], false],
  ["129-byte name", [m("alertname", "A"), m(NAME_129, "x")], false],
  ["empty value", [m("alertname", "A"), m("host", "")], false],
  ["257-byte value", [m("alertname", "A"), m("host", VALUE_257)], false],
  ["duplicate name", [m("alertname", "A"), m("host", "a"), m("host", "b")], false],
  ["missing alertname", [m("host", "host-01.example.com")], false],
  ["empty scope", [], false],
  ["25 matchers", [m("alertname", "A"), ...Array.from({ length: 24 }, (_, i) => m(`l${i}`, "x"))], false],
];

function schemaAccepts(matchers: readonly SilenceMatcherInput[]): boolean {
  return createSilenceBodySchema.safeParse({
    fingerprint: "0000000000000001",
    matchers,
    endsAt: "2026-01-01T01:00:00.000Z",
    rationale: "Example maintenance window",
  }).success;
}

describe("default-scope parity fixture", () => {
  interface ParityCase {
    readonly name: string;
    readonly labels: Readonly<Record<string, string>>;
    readonly expected: readonly SilenceMatcherInput[] | null;
  }
  const path = join(import.meta.dir, "../../../contract/fixtures/scope/default-scope.json");
  const { cases } = JSON.parse(readFileSync(path, "utf8")) as { cases: readonly ParityCase[] };

  test("carries the ten cases in table order", () => {
    expect(cases.map((c) => c.name)).toEqual([
      "host-only", "host-and-service", "host-empty-service", "empty-host-falls-back", "no-host-all-labels",
      "all-labels-ordering", "no-alertname", "empty-alertname", "cap-at-24", "unbounded-value-kept",
    ]);
  });

  test("each expected equals defaultSilenceScope(labels)", () => {
    for (const c of cases) expect({ name: c.name, scope: defaultSilenceScope(c.labels) }).toEqual({ name: c.name, scope: c.expected });
  });

  test("the cases pin code-unit order, the cap and the null scopes", () => {
    const byName = new Map(cases.map((c) => [c.name, c.expected]));
    expect(byName.get("all-labels-ordering")?.map((m) => m.name)).toEqual(["alertname", "Zeta", "_x", "alpha"]);
    expect(byName.get("cap-at-24")).toHaveLength(CONTRACT_LIMITS.mutation.matchersMax);
    expect(byName.get("no-alertname")).toBeNull();
    expect(byName.get("empty-alertname")).toBeNull();
  });
});

describe("scopeWithinBounds", () => {
  test.each(TABLE.map(([label, scope, ok]) => [label, scope, ok] as const))("%s", (_label, scope, ok) => {
    expect(scopeWithinBounds(scope)).toBe(ok);
  });

  test("agrees with createSilenceBodySchema on every table case", () => {
    for (const [label, scope] of TABLE) {
      expect({ label, ok: scopeWithinBounds(scope) }).toEqual({ label, ok: schemaAccepts(scope) });
    }
  });

  test("rejects a lone surrogate in a value or a name", () => {
    expect(scopeWithinBounds([m("alertname", "A"), m("host", "x\uD800")])).toBe(false);
    expect(scopeWithinBounds([m("alertname", "A\uDC00")])).toBe(false);
    // A well-formed astral pair is fine.
    expect(scopeWithinBounds([m("alertname", "A😀")])).toBe(true);
  });

  test("accepts every defaultSilenceScope output built from in-bounds labels", () => {
    const cases: Record<string, string>[] = [
      { alertname: "ExampleHostDown", host: "host-01.example.com" },
      { alertname: "ExampleHostDown", host: "host-01.example.com", service: "example-service", severity: "critical" },
      { alertname: "ExampleDiskFull", target: "db-01.example.com", severity: "warning", instance: "db-01:9100" },
      { alertname: "A", Zeta: "1", _x: "2", alpha: "3" },
      Object.fromEntries([["alertname", "A"], ...Array.from({ length: 40 }, (_, i) => [`k${i}`, `v${i}`])]),
    ];
    for (const labels of cases) {
      const scope = defaultSilenceScope(labels);
      expect(scope).not.toBeNull();
      expect(scopeWithinBounds(scope!)).toBe(true);
      expect(schemaAccepts(scope!)).toBe(true);
    }
  });

  test("an out-of-bounds default scope is detected", () => {
    const scope = defaultSilenceScope({ alertname: "A", host: VALUE_257 });
    expect(scopeWithinBounds(scope!)).toBe(false);
    expect(schemaAccepts(scope!)).toBe(false);
  });
});
