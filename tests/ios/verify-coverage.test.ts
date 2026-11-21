/**
 * The iOS verify script's coverage matcher (`pulse_coverage_percent` in apps/ios/scripts/lib.sh), fed sample
 * `xccov view --report --only-targets` text. Plain bash and awk, so it runs on Linux CI as well as macOS.
 */
import { describe, expect, test } from "bun:test";
import { resolve } from "node:path";

const LIB = resolve(import.meta.dir, "..", "..", "apps", "ios", "scripts", "lib.sh");

const REPORT = [
  "ID Name                       # Source Files Coverage",
  "-- -------------------------- -------------- -------------------",
  "1  PulseKit.framework         12             72.40% (181/250)",
  "2  ConnectionStore.framework  11             91.25% (730/800)",
  "3  PulseKitTests.xctest       8              98.00% (49/50)",
  "4  ConnectionStoreTests.xctest 9             99.10% (110/111)",
  "",
].join("\n");

function match(target: string, report: string): { stdout: string; exitCode: number } {
  const run = Bun.spawnSync(["bash", "-c", 'source "$1" && pulse_coverage_percent "$2"', "bash", LIB, target], {
    stdin: new TextEncoder().encode(report),
    stdout: "pipe",
    stderr: "pipe",
  });
  return { stdout: run.stdout.toString(), exitCode: run.exitCode };
}

describe("verify coverage matcher", () => {
  test("prints the framework percentage, not its test bundle's", () => {
    expect(match("PulseKit", REPORT)).toEqual({ stdout: "72.40\n", exitCode: 0 });
    expect(match("ConnectionStore", REPORT)).toEqual({ stdout: "91.25\n", exitCode: 0 });
  });

  test("never returns a test-bundle row, even when the framework row is absent", () => {
    const onlyTests = REPORT.split("\n").filter((line) => !line.includes(".framework")).join("\n");
    expect(match("PulseKit", onlyTests)).toEqual({ stdout: "", exitCode: 0 });
    expect(match("ConnectionStore", onlyTests)).toEqual({ stdout: "", exitCode: 0 });
  });

  test("a target with no row prints nothing", () => {
    expect(match("Settings", REPORT).stdout).toBe("");
  });

  test("header lines are never read as rows", () => {
    expect(match("Name", REPORT).stdout).toBe("");
  });
});
