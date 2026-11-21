/**
 * Generates the iOS pin of the web status maps:
 * apps/ios/Packages/PulseApp/Sources/AppShell/Resources/web-status-tables.json.
 *
 *   bun run ios:status-tables           write the file
 *   bun run ios:status-tables --check   exit 1 when the committed file differs
 *
 * Exit codes: 0 written or up to date, 1 drift (--check), 2 usage, 3 generation or I/O error.
 */
import { readFile, writeFile } from "node:fs/promises";
import { resolve } from "node:path";

import { type StatusMap, type StatusPresentation, type Tone, TONES } from "../../apps/web/src/client/ui/lib/status";
import { ALERT_SEVERITY, ALERT_STATE, TARGET_STATUS } from "../../apps/web/src/client/ui/status/index";

/** Repository-relative output path. */
export const OUTPUT_PATH = "apps/ios/Packages/PulseApp/Sources/AppShell/Resources/web-status-tables.json";

/** Bumped only if the JSON shape changes; `StatusTableParityTests` asserts it. */
export const FORMAT_VERSION = 1 as const;

/** The failure message of the freshness test and of `--check`. */
export const DRIFT_MESSAGE =
  "web status maps changed; run `bun run ios:status-tables` and commit apps/ios/…/web-status-tables.json";

const REPO_ROOT = resolve(import.meta.dir, "..", "..");

/** A web badge variant; the web omits it for the default. */
export type PinnedVariant = NonNullable<StatusPresentation["variant"]>;

const VARIANTS: ReadonlySet<string> = new Set<PinnedVariant>(["soft", "outline", "dot"]);

/** One pinned entry: always all four fields. */
export interface PinnedEntry {
  readonly icon: string;
  readonly label: string;
  readonly tone: Tone;
  readonly variant: PinnedVariant;
}

/** The whole pinned document. */
export interface PinnedTables {
  readonly formatVersion: typeof FORMAT_VERSION;
  readonly maps: {
    readonly alertSeverity: Readonly<Record<string, PinnedEntry>>;
    readonly alertState: Readonly<Record<string, PinnedEntry>>;
    readonly targetStatus: Readonly<Record<string, PinnedEntry>>;
  };
}

/** A web entry the pin cannot represent. */
export class StatusTablesError extends Error {
  constructor(message: string) {
    super(message);
    this.name = "StatusTablesError";
  }
}

/** Code-unit order, independent of locale. */
function compareCodeUnits(a: string, b: string): number {
  return a < b ? -1 : a > b ? 1 : 0;
}

function pinEntry(map: string, key: string, entry: StatusPresentation): PinnedEntry {
  if (/^\d+$/.test(key)) throw new StatusTablesError(`${map}.${key}: integer-like keys break key ordering`);
  if (!TONES.includes(entry.tone)) throw new StatusTablesError(`${map}.${key}: unknown tone "${entry.tone}"`);
  if (entry.label.length === 0) throw new StatusTablesError(`${map}.${key}: empty label`);
  if (entry.icon.length === 0) throw new StatusTablesError(`${map}.${key}: empty icon`);
  const variant = entry.variant ?? "soft";
  if (!VARIANTS.has(variant)) throw new StatusTablesError(`${map}.${key}: unknown variant "${variant}"`);
  return { icon: entry.icon, label: entry.label, tone: entry.tone, variant };
}

function pinMap<S extends string>(name: string, map: StatusMap<S>): Record<string, PinnedEntry> {
  const out: Record<string, PinnedEntry> = {};
  for (const key of (Object.keys(map) as S[]).sort(compareCodeUnits)) out[key] = pinEntry(name, key, map[key]);
  return out;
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

/** Builds the pin from the imported web maps. Throws `StatusTablesError` on an unrepresentable entry. */
export function buildStatusTables(): PinnedTables {
  return {
    formatVersion: FORMAT_VERSION,
    maps: {
      alertSeverity: pinMap("alertSeverity", ALERT_SEVERITY),
      alertState: pinMap("alertState", ALERT_STATE),
      targetStatus: pinMap("targetStatus", TARGET_STATUS),
    },
  };
}

/** The exact bytes of the committed file, as a string: sorted, 2-space indent, one trailing newline. */
export function renderStatusTables(tables: PinnedTables = buildStatusTables()): string {
  return `${JSON.stringify(sortKeys(tables), null, 2)}\n`;
}

/**
 * Reads the committed file. Returns `null` when it is missing or is not valid UTF-8, and the caller treats both as
 * drift. A BOM is kept (`ignoreBOM: true`), so string equality is byte equality.
 */
export async function readCommitted(path: string): Promise<string | null> {
  let bytes: Uint8Array;
  try {
    bytes = await readFile(path);
  } catch (error) {
    if (typeof error === "object" && error !== null && (error as { code?: unknown }).code === "ENOENT") return null;
    throw error;
  }
  try {
    return new TextDecoder("utf-8", { fatal: true, ignoreBOM: true }).decode(bytes);
  } catch {
    return null;
  }
}

/** CLI entry. `repoRoot` is a test seam. */
export async function main(argv: readonly string[], repoRoot: string = REPO_ROOT): Promise<number> {
  const check = argv.includes("--check");
  if (argv.some((arg) => arg !== "--check")) {
    console.error("usage: bun run ios:status-tables [--check]");
    return 2;
  }
  try {
    const rendered = renderStatusTables();
    const path = resolve(repoRoot, OUTPUT_PATH);
    if (check) {
      if ((await readCommitted(path)) === rendered) return 0;
      console.error(DRIFT_MESSAGE);
      return 1;
    }
    await writeFile(path, rendered, "utf8");
    console.log(`wrote ${OUTPUT_PATH}`);
    return 0;
  } catch (error) {
    console.error(`status-tables: ${error instanceof Error ? error.message : String(error)}`);
    return 3;
  }
}

if (import.meta.main) process.exit(await main(process.argv.slice(2)));
