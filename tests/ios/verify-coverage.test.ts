/**
 * The iOS verify script's coverage calculation (`pulse_coverage_percent` in apps/ios/scripts/lib.sh), fed a trimmed
 * report in the shape of `xcrun xccov view --report --json`. The libraries are linked statically into their test
 * bundles, so the report has no PulseKit or ConnectionStore target: their sources appear as files inside each test
 * bundle that links them. Plain bash, jq and awk, so it runs on Linux CI as well as macOS.
 */
import { describe, expect, test } from "bun:test";
import { resolve } from "node:path";

const LIB = resolve(import.meta.dir, "..", "..", "apps", "ios", "scripts", "lib.sh");
const VERIFY = resolve(import.meta.dir, "..", "..", "apps", "ios", "scripts", "verify");
const ROOT = "/Users/USER/pulse/apps/ios";
const PULSEKIT = "/Packages/PulseKit/Sources/PulseKit/";
const STORE = "/Packages/PulseApp/Sources/ConnectionStore/";

function file(path: string, coveredLines: number, executableLines: number) {
  const name = path.split("/").pop();
  return {
    coveredLines,
    executableLines,
    functions: [{ coveredLines: 1, executableLines: 1, executionCount: 3, lineCoverage: 1, lineNumber: 9, name: "f" }],
    lineCoverage: coveredLines / executableLines,
    name,
    path: `${ROOT}${path}`,
  };
}

function target(name: string, files: ReturnType<typeof file>[]) {
  const coveredLines = files.reduce((n, f) => n + f.coveredLines, 0);
  const executableLines = files.reduce((n, f) => n + f.executableLines, 0);
  return { buildProductPath: `${ROOT}/.build/${name}`, coveredLines, executableLines, files, name };
}

/** Real report shape: test-bundle targets only, library sources repeated across the bundles that link them. */
const REPORT = {
  coveredLines: 0,
  executableLines: 0,
  lineCoverage: 0,
  targets: [
    target("PulseKitTests", [
      file(`${PULSEKIT}Client/Classifier.swift`, 169, 175),
      file(`${PULSEKIT}Events/SSEParser.swift`, 80, 100),
      file("/Packages/PulseKit/Tests/PulseKitTests/ClassifierTests.swift", 400, 400),
    ]),
    target("ConnectionStoreTests", [
      file(`${STORE}SerialLane.swift`, 31, 32),
      file(`${STORE}ServerRegistry.swift`, 60, 70),
      file(`${PULSEKIT}Events/SSEParser.swift`, 40, 100),
    ]),
    target("ReleaseGuardTests", [file(`${STORE}SerialLane.swift`, 10, 32)]),
    target("PulseUITests.xctest", []),
  ],
};

function coverage(dir: string, report: unknown): { stdout: string; exitCode: number } {
  const run = Bun.spawnSync(["bash", "-c", 'source "$1" && pulse_coverage_percent "$2"', "bash", LIB, dir], {
    stdin: new TextEncoder().encode(JSON.stringify(report)),
    stdout: "pipe",
    stderr: "pipe",
  });
  return { stdout: run.stdout.toString(), exitCode: run.exitCode };
}

/** The `COVERAGE_SOURCES` entries of scripts/verify, in order. */
async function coverageSources(): Promise<string[]> {
  const text = await Bun.file(VERIFY).text();
  const block = text.match(/^COVERAGE_SOURCES=\(\n([\s\S]*?)^\)/m);
  const body = block?.[1];
  if (body === undefined) throw new Error("COVERAGE_SOURCES not found in apps/ios/scripts/verify");
  return [...body.matchAll(/"([^"]+)"/g)].map((m) => m[1] ?? "");
}

describe("verify coverage sources", () => {
  test("reports the seven libraries over their own source trees", async () => {
    expect(await coverageSources()).toEqual([
      "PulseKit:/Packages/PulseKit/Sources/PulseKit/",
      "ConnectionStore:/Packages/PulseApp/Sources/ConnectionStore/",
      "MonitoringCore:/Packages/PulseKit/Sources/MonitoringCore/",
      "Monitoring:/Packages/PulseApp/Sources/Monitoring/",
      "NotificationsCore:/Packages/PulseKit/Sources/NotificationsCore/",
      "Notifications:/Packages/PulseApp/Sources/Notifications/",
      "GlanceCore:/Packages/PulseKit/Sources/GlanceCore/",
    ]);
  });

  test("every entry names an existing source directory", async () => {
    for (const entry of await coverageSources()) {
      const dir = entry.slice(entry.indexOf(":") + 1);
      const run = Bun.spawnSync(["test", "-d", resolve(import.meta.dir, "..", "..", "apps", "ios") + dir]);
      expect(run.exitCode, entry).toBe(0);
    }
  });
});

describe("verify coverage calculation", () => {
  test("sums each library's own sources, not its test bundle's", () => {
    // PulseKit: Classifier 169/175 + SSEParser at its best entry 80/100 = 249/275; the test source is excluded.
    expect(coverage(PULSEKIT, REPORT)).toEqual({ stdout: "90.55 249/275\n", exitCode: 0 });
    // ConnectionStore: SerialLane at its best entry 31/32 + ServerRegistry 60/70 = 91/102.
    expect(coverage(STORE, REPORT)).toEqual({ stdout: "89.22 91/102\n", exitCode: 0 });
  });

  test("a source file linked into several bundles counts once", () => {
    const once = { ...REPORT, targets: [REPORT.targets[1], REPORT.targets[2]] };
    expect(coverage(STORE, once).stdout).toBe("89.22 91/102\n");
  });

  test("a source tree with no file in the report prints nothing", () => {
    expect(coverage("/Packages/PulseApp/Sources/Settings/", REPORT)).toEqual({ stdout: "", exitCode: 0 });
    expect(coverage(PULSEKIT, { targets: [] })).toEqual({ stdout: "", exitCode: 0 });
  });

  test("a report without any library target name still yields a figure", () => {
    const names = REPORT.targets.map((t) => t.name);
    expect(names).not.toContain("PulseKit");
    expect(names).not.toContain("ConnectionStore");
    expect(coverage(PULSEKIT, REPORT).stdout).not.toBe("");
  });
});
