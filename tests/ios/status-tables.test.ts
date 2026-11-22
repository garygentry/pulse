/**
 * The iOS status-table pin: the committed web-status-tables.json must be byte-equal to what the
 * generator makes from the web maps now. Runs under `bun test` on Linux CI, so a web-only change that breaks iOS
 * parity fails on that PR.
 */
import { describe, expect, test } from "bun:test";
import { resolve } from "node:path";

import { ALERT_INTERVAL, ALERT_SEVERITY, ALERT_STATE, TARGET_STATUS } from "../../apps/web/src/client/ui/status/index";
import {
  buildStatusTables,
  DRIFT_MESSAGE,
  FORMAT_VERSION,
  INDIRECTION_SOURCES,
  type IndirectionName,
  OUTPUT_PATH,
  readCommitted,
  renderStatusTables,
} from "../../scripts/ios/status-tables";

const REPO_ROOT = resolve(import.meta.dir, "..", "..");

describe("ios: web status tables pin", () => {
  test("committed web-status-tables.json is byte-equal to the generator output", async () => {
    const committed = await readCommitted(resolve(REPO_ROOT, OUTPUT_PATH));
    expect(committed, DRIFT_MESSAGE).toBe(renderStatusTables());
  });

  test("pins exactly targetStatus, alertSeverity, alertState and alertInterval", () => {
    const tables = buildStatusTables();
    expect(FORMAT_VERSION).toBe(2);
    expect(tables.formatVersion).toBe(FORMAT_VERSION);
    expect(Object.keys(tables.maps).sort()).toEqual(["alertInterval", "alertSeverity", "alertState", "targetStatus"]);
  });

  test("every web key is pinned with four fields and the default variant written as soft", () => {
    const tables = buildStatusTables();
    const sources = [
      ["targetStatus", TARGET_STATUS],
      ["alertSeverity", ALERT_SEVERITY],
      ["alertState", ALERT_STATE],
      ["alertInterval", ALERT_INTERVAL],
    ] as const;
    for (const [name, source] of sources) {
      const pinned = tables.maps[name];
      expect(Object.keys(pinned)).toEqual(Object.keys(source).sort());
      for (const [key, entry] of Object.entries(source)) {
        expect(pinned[key]).toEqual({
          icon: entry.icon,
          label: entry.label,
          tone: entry.tone,
          variant: entry.variant ?? "soft",
        });
      }
    }
  });

  test("pins exactly the seven indirections", () => {
    const tables = buildStatusTables();
    expect(Object.keys(tables.indirections).sort()).toEqual([
      "coverage",
      "declaredScrape",
      "findingSeverity",
      "health",
      "ruleHealth",
      "scrapeHealth",
      "swimRow",
    ]);
  });

  test("every indirection equals its sorted source and maps only to targetStatus keys", () => {
    const tables = buildStatusTables();
    const statusKeys = new Set(Object.keys(TARGET_STATUS));
    for (const name of Object.keys(INDIRECTION_SOURCES) as IndirectionName[]) {
      const source: Readonly<Record<string, string>> = INDIRECTION_SOURCES[name];
      const pinned = tables.indirections[name];
      expect(Object.keys(pinned)).toEqual(Object.keys(source).sort());
      expect(pinned).toEqual({ ...source });
      for (const value of Object.values(pinned)) expect(statusKeys.has(value)).toBe(true);
    }
  });

  test("rendering ends with exactly one newline", () => {
    const rendered = renderStatusTables();
    expect(rendered.endsWith("}\n")).toBe(true);
    expect(rendered.endsWith("\n\n")).toBe(false);
  });
});
