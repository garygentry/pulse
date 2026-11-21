/**
 * The iOS status-table pin: the committed web-status-tables.json must be byte-equal to what the
 * generator makes from the web maps now. Runs under `bun test` on Linux CI, so a web-only change that breaks iOS
 * parity fails on that PR.
 */
import { describe, expect, test } from "bun:test";
import { resolve } from "node:path";

import { ALERT_SEVERITY, ALERT_STATE, TARGET_STATUS } from "../../apps/web/src/client/ui/status/index";
import {
  buildStatusTables,
  DRIFT_MESSAGE,
  FORMAT_VERSION,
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

  test("pins exactly targetStatus, alertSeverity and alertState", () => {
    const tables = buildStatusTables();
    expect(tables.formatVersion).toBe(FORMAT_VERSION);
    expect(Object.keys(tables.maps).sort()).toEqual(["alertSeverity", "alertState", "targetStatus"]);
  });

  test("every web key is pinned with four fields and the default variant written as soft", () => {
    const tables = buildStatusTables();
    const sources = [
      ["targetStatus", TARGET_STATUS],
      ["alertSeverity", ALERT_SEVERITY],
      ["alertState", ALERT_STATE],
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

  test("rendering ends with exactly one newline", () => {
    const rendered = renderStatusTables();
    expect(rendered.endsWith("}\n")).toBe(true);
    expect(rendered.endsWith("\n\n")).toBe(false);
  });
});
