/**
 * The iOS push configuration pin: the entitlements file, the xcconfig variables and the Info.plist keys the
 * Notifications module depends on. A background-task identifier missing from either Info.plist is a launch crash, and
 * a critical-alerts entitlement would need an Apple grant the app does not have. Text-only parsing, so it runs on
 * Linux CI as well as macOS.
 */
import { describe, expect, test } from "bun:test";
import { readFileSync } from "node:fs";
import { resolve } from "node:path";

const IOS = resolve(import.meta.dir, "..", "..", "apps", "ios");
const read = (path: string) => readFileSync(resolve(IOS, path), "utf8");

/** The value element that follows `<key>name</key>` at the top level of a plist dict, or `undefined`. */
function plistValue(text: string, name: string): string | undefined {
  const escaped = name.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
  const match = new RegExp(`<key>${escaped}</key>\\s*(<true/>|<false/>|<string>[^<]*</string>|<array>[\\s\\S]*?</array>)`)
    .exec(text);
  return match?.[1];
}

/** The `<string>` items of a plist array value. */
function arrayStrings(value: string | undefined): string[] {
  if (value === undefined || !value.startsWith("<array>")) return [];
  return [...value.matchAll(/<string>([^<]*)<\/string>/g)].map((m) => m[1] ?? "");
}

/** `NAME = value` assignments of an xcconfig, comments dropped. */
function xcconfig(path: string): Map<string, string> {
  const result = new Map<string, string>();
  for (const raw of read(path).split("\n")) {
    const line = raw.replace(/\/\/.*$/, "").trim();
    const match = /^([A-Z_][A-Z0-9_]*(?:\[[^\]]*\])?)\s*=\s*(.*)$/.exec(line);
    if (match) result.set(match[1] ?? "", (match[2] ?? "").trim());
  }
  return result;
}

describe("Pulse.entitlements", () => {
  const text = read("Config/Pulse.entitlements");

  test("aps-environment comes from the build setting", () => {
    expect(plistValue(text, "aps-environment")).toBe("<string>$(PULSE_APS_ENVIRONMENT)</string>");
  });

  test("time-sensitive notifications are on", () => {
    expect(plistValue(text, "com.apple.developer.usernotifications.time-sensitive")).toBe("<true/>");
  });

  test("there is no critical-alerts entitlement", () => {
    expect(text).not.toContain("critical-alerts");
  });

  test("the app group comes from the build setting", () => {
    expect(arrayStrings(plistValue(text, "com.apple.security.application-groups"))).toEqual(["$(PULSE_APP_GROUP)"]);
  });

  test("exactly the three keys", () => {
    expect([...text.matchAll(/<key>([^<]*)<\/key>/g)].map((m) => m[1])).toEqual([
      "aps-environment",
      "com.apple.developer.usernotifications.time-sensitive",
      "com.apple.security.application-groups",
    ]);
  });
});

describe("xcconfig", () => {
  test("Base makes the entitlements opt-in, before Local.xcconfig", () => {
    const base = xcconfig("Config/Base.xcconfig");
    expect(base.get("PULSE_CODE_SIGN_ENTITLEMENTS")).toBe("");
    expect(base.get("CODE_SIGN_ENTITLEMENTS")).toBe("$(PULSE_CODE_SIGN_ENTITLEMENTS)");
    const text = read("Config/Base.xcconfig");
    const include = text.indexOf('#include? "Local.xcconfig"');
    expect(include).toBeGreaterThan(-1);
    expect(text.indexOf("CODE_SIGN_ENTITLEMENTS =")).toBeLessThan(include);
    expect(text.indexOf("PULSE_CODE_SIGN_ENTITLEMENTS =")).toBeLessThan(include);
  });

  test("Debug uses the development APNs environment and the sandbox push environment", () => {
    const debug = xcconfig("Config/Debug.xcconfig");
    expect(debug.get("PULSE_APS_ENVIRONMENT")).toBe("development");
    expect(debug.get("PULSE_PUSH_ENVIRONMENT")).toBe("sandbox");
  });

  test("Release uses production for both", () => {
    const release = xcconfig("Config/Release.xcconfig");
    expect(release.get("PULSE_APS_ENVIRONMENT")).toBe("production");
    expect(release.get("PULSE_PUSH_ENVIRONMENT")).toBe("production");
  });

  test("Local.example documents the opt-in as a commented line only", () => {
    const text = read("Config/Local.example.xcconfig");
    expect(text).toContain("// PULSE_CODE_SIGN_ENTITLEMENTS = Config/Pulse.entitlements");
    expect(xcconfig("Config/Local.example.xcconfig").has("PULSE_CODE_SIGN_ENTITLEMENTS")).toBe(false);
  });
});

describe.each(["Pulse/Info.plist", "Pulse/Info-Debug.plist"])("%s", (path) => {
  const text = read(path);

  test("UIBackgroundModes is exactly [fetch]", () => {
    expect(arrayStrings(plistValue(text, "UIBackgroundModes"))).toEqual(["fetch"]);
    expect(text).not.toContain("remote-notification");
  });

  test("the push refresh task identifier is permitted", () => {
    expect(arrayStrings(plistValue(text, "BGTaskSchedulerPermittedIdentifiers"))).toEqual([
      "$(PRODUCT_BUNDLE_IDENTIFIER).push-refresh",
    ]);
  });

  test("PulsePushEnvironment comes from the build setting", () => {
    expect(plistValue(text, "PulsePushEnvironment")).toBe("<string>$(PULSE_PUSH_ENVIRONMENT)</string>");
  });
});

describe("parsers can fail", () => {
  test("a missing key and a non-array value", () => {
    expect(plistValue("<dict><key>A</key><true/></dict>", "B")).toBeUndefined();
    expect(arrayStrings("<string>fetch</string>")).toEqual([]);
    expect(arrayStrings(plistValue("<key>M</key><array><string>fetch</string><string>x</string></array>", "M")))
      .toEqual(["fetch", "x"]);
  });
});
