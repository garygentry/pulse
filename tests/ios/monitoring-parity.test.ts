/**
 * The iOS monitoring parity pin: both committed files must be byte-equal to what the generator produces from the
 * web models and the contract fixtures now. Runs under `bun test` on Linux CI, so a web-only change that breaks
 * iOS parity fails on that PR.
 */
import { beforeAll, describe, expect, test } from "bun:test";
import { appendFile, cp, mkdtemp, rm, symlink } from "node:fs/promises";
import { tmpdir } from "node:os";
import { dirname, resolve } from "node:path";

import {
  APP_DIFFERENCES,
  buildParity,
  type CopyArea,
  type CoreArea,
  DRIFT_MESSAGE,
  FORMAT_VERSION,
  loadIndex,
  main,
  MAX_OUTPUT_BYTES,
  OUTPUT_PATHS,
  type ParityCase,
  type ParityDocument,
  readCommitted,
  renderParity,
} from "../../scripts/ios/monitoring-parity";

const REPO_ROOT = resolve(import.meta.dir, "..", "..");

const CORE_AREA_NAMES: readonly CoreArea[] = [
  "routingTaxonomy", "firingRows", "facets", "related", "alertLanes", "silences", "alertRows", "alertRoutes",
  "safeLinks", "overviewModel", "overviewEffectiveStatus", "estateSearch", "inventory", "coverage",
  "estateEffectiveStatus", "findings", "laneTree", "problemHosts", "severityRows", "swimHref", "timelineRoutes",
  "clock", "collator", "historyErrors", "chartValue", "indirections", "wire",
];

const COPY_AREA_NAMES: readonly CopyArea[] = [
  "copy", "sourceHeadlines", "historyMessages", "availabilityLabels", "a11yLabels", "swimText", "timelineText",
  "overviewPreferences",
];

let core: ParityDocument<CoreArea>;
let copy: ParityDocument<CopyArea>;

beforeAll(async () => {
  ({ core, copy } = await buildParity(REPO_ROOT));
});

function allCases(doc: ParityDocument<string>): [string, ParityCase][] {
  return Object.entries(doc.cases as Record<string, readonly ParityCase[]>).flatMap(([area, cases]) =>
    cases.map((c): [string, ParityCase] => [area, c]),
  );
}

describe("ios: web monitoring parity pin", () => {
  test("committed parity files are byte-equal to the generator output", async () => {
    expect(await readCommitted(resolve(REPO_ROOT, OUTPUT_PATHS.core)), DRIFT_MESSAGE).toBe(renderParity(core));
    expect(await readCommitted(resolve(REPO_ROOT, OUTPUT_PATHS.copy)), DRIFT_MESSAGE).toBe(renderParity(copy));
  });

  test("format version and exact area sets", () => {
    expect(core.formatVersion).toBe(FORMAT_VERSION);
    expect(copy.formatVersion).toBe(FORMAT_VERSION);
    expect(Object.keys(core.cases).sort()).toEqual([...CORE_AREA_NAMES].sort());
    expect(Object.keys(copy.cases).sort()).toEqual([...COPY_AREA_NAMES].sort());
  });

  test("every fixture input is an index entry and every id is unique", async () => {
    const index = await loadIndex(REPO_ROOT);
    const known = new Set(index.fixtures.map((e) => `${e.operation}|${e.scenario}|${e.path}`));
    const check = (ref: { operation: string; scenario: string; path: string } | null, where: string): void => {
      if (ref === null) return;
      expect(known.has(`${ref.operation}|${ref.scenario}|${ref.path}`), where).toBe(true);
    };
    for (const doc of [core, copy] as ParityDocument<string>[]) {
      for (const [area, cases] of Object.entries(doc.cases as Record<string, readonly ParityCase[]>)) {
        const ids = cases.map((c) => c.id);
        expect(new Set(ids).size, `${area} ids`).toBe(ids.length);
      }
      for (const [area, c] of allCases(doc)) {
        const where = `${area}/${c.id}`;
        if (c.input.kind === "fixture") check(c.input, where);
        if (c.input.kind === "fixtures") for (const part of Object.values(c.input.parts)) check(part, where);
      }
    }
  });

  test("the heartbeat case exists and records heartbeatPositions [1]", () => {
    const rows = core.cases.firingRows;
    const heartbeat = rows.find((c) => c.id === "synthetic/heartbeat");
    expect(heartbeat).toBeDefined();
    expect((heartbeat?.expected as { heartbeatPositions: number[] }).heartbeatPositions).toEqual([1]);
    for (const c of rows.filter((r) => r.input.kind === "fixture")) {
      expect((c.expected as { heartbeatPositions: number[] }).heartbeatPositions, c.id).toEqual([]);
    }
  });

  test("differences are exactly APP_DIFFERENCES", () => {
    expect(core.differences).toEqual(APP_DIFFERENCES);
    expect(core.differences).toEqual([
      { area: "historyErrors", code: "INVALID_REQUEST", field: "retryable", app: true, reason: "REQ-HIST-05" },
    ]);
    expect(copy.differences).toEqual([]);
  });

  test("renders end with exactly one newline and stay under MAX_OUTPUT_BYTES", () => {
    for (const doc of [core, copy] as ParityDocument<string>[]) {
      const rendered = renderParity(doc);
      expect(rendered.endsWith("}\n")).toBe(true);
      expect(rendered.endsWith("\n\n")).toBe(false);
      expect(Buffer.byteLength(rendered, "utf8")).toBeLessThanOrEqual(MAX_OUTPUT_BYTES);
    }
  });

  test("every area has cases, and the pinned app rules hold", () => {
    for (const area of CORE_AREA_NAMES) expect(core.cases[area].length, area).toBeGreaterThan(0);
    for (const area of COPY_AREA_NAMES) expect(copy.cases[area].length, area).toBeGreaterThan(0);
    expect(copy.cases.swimText.map((c) => c.id)).toEqual(core.cases.swimHref.map((c) => c.id));
    const link = core.cases.safeLinks.find((c) => (c.args as { url: string }).url === "https://user:pw@example.com/");
    expect((link?.expected as { app: boolean }).app).toBe(false);
    const bogus = core.cases.alertRoutes.filter((c) => (c.args as { query?: string }).query === "ack=bogus");
    expect(bogus.length).toBeGreaterThan(0);
    for (const c of bogus) expect((c.expected as { appRejects: string | null }).appRejects).toBe("ack");
    const invalid = core.cases.historyErrors.find((c) => c.id === "code=INVALID_REQUEST");
    expect((invalid?.expected as { retryable: boolean }).retryable).toBe(false);
    for (const severity of ["Critical", " critical", "", "page"]) {
      expect(core.cases.severityRows.some((c) => (c.args as { severity?: string }).severity === severity), severity).toBe(true);
    }
    for (const c of core.cases.severityRows) {
      const maxSize = c.input.kind === "fixtures" && (c.input.parts.history?.scenario ?? "").startsWith("max-size");
      for (const row of c.expected as { ordered: unknown }[]) {
        if (Array.isArray(row.ordered)) expect(maxSize && row.ordered.length > 64, c.id).toBe(false);
        else expect((row.ordered as { head: unknown[] }).head.length, c.id).toBe(64);
      }
    }
  });

  test("usage errors exit 2", async () => {
    expect(await main(["--bogus"], REPO_ROOT)).toBe(2);
  });

  test("--check exits 0 on fresh outputs and 1 after a one-byte edit of either file", async () => {
    const root = await mkdtemp(resolve(tmpdir(), "monitoring-parity-"));
    try {
      await symlink(resolve(REPO_ROOT, "contract"), resolve(root, "contract"));
      const copyOutputs = async () => {
        for (const path of [OUTPUT_PATHS.core, OUTPUT_PATHS.copy]) {
          await cp(resolve(REPO_ROOT, path), resolve(root, path), { recursive: false, force: true });
        }
      };
      for (const path of [OUTPUT_PATHS.core, OUTPUT_PATHS.copy]) {
        await cp(dirname(resolve(REPO_ROOT, path)), dirname(resolve(root, path)), { recursive: true });
      }
      expect(await main(["--check"], root)).toBe(0);
      for (const path of [OUTPUT_PATHS.core, OUTPUT_PATHS.copy]) {
        await copyOutputs();
        await appendFile(resolve(root, path), " ");
        expect(await main(["--check"], root)).toBe(1);
      }
    } finally {
      await rm(root, { recursive: true, force: true });
    }
  }, 120_000);
});
