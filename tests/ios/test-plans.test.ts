/**
 * The iOS test plans: Verify runs every unit and UI target (16), skipping only the Screenshots and the
 * on-device scroll-performance classes; Performance runs only the scroll-performance class.
 */
import { describe, expect, test } from "bun:test";
import { resolve } from "node:path";

const PLANS = resolve(import.meta.dir, "..", "..", "apps", "ios", "Pulse.xcodeproj", "xcshareddata", "xctestplans");

interface TestTarget {
  readonly target: { readonly name: string };
  readonly selectedTests?: readonly string[];
  readonly skippedTests?: readonly string[];
}
interface TestPlan {
  readonly defaultOptions?: { readonly codeCoverage?: unknown; readonly testTimeoutsEnabled?: unknown };
  readonly testTargets: readonly TestTarget[];
}

async function plan(name: string): Promise<TestPlan> {
  return (await Bun.file(resolve(PLANS, `${name}.xctestplan`)).json()) as TestPlan;
}

describe("ios test plans", () => {
  test("Verify lists the 16 test targets and skips only Screenshots and scroll performance", async () => {
    const verify = await plan("Verify");
    expect(verify.testTargets.map((t) => t.target.name)).toEqual([
      "PulseKitTests",
      "PulseMockTests",
      "MonitoringCoreTests",
      "NotificationsCoreTests",
      "GlanceCoreTests",
      "ConnectionStoreTests",
      "AppShellTests",
      "StatusUITests",
      "OnboardingTests",
      "SettingsTests",
      "DiagnosticsTests",
      "DebugSupportTests",
      "MonitoringTests",
      "NotificationsTests",
      "GlanceTests",
      "PulseUITests",
    ]);
    const skipped = verify.testTargets.flatMap((t) => (t.skippedTests ?? []).map((s) => `${t.target.name}/${s}`));
    expect(skipped.sort()).toEqual(["PulseUITests/MonitoringScrollPerformanceTests", "PulseUITests/ScreenshotTests"]);
  });

  test("Verify enforces each UI suite's executionTimeAllowance", async () => {
    const verify = await plan("Verify");
    expect(verify.defaultOptions?.testTimeoutsEnabled).toBe(true);
  });

  test("Performance runs only MonitoringScrollPerformanceTests, coverage off", async () => {
    const performance = await plan("Performance");
    expect(performance.testTargets.map((t) => t.target.name)).toEqual(["PulseUITests"]);
    expect(performance.testTargets[0]?.selectedTests).toEqual(["MonitoringScrollPerformanceTests"]);
    expect(performance.defaultOptions?.codeCoverage).toBe(false);
  });
});
