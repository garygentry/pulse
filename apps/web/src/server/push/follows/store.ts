// Follow registry store: loads `<dataDir>/push/follows.json`, serves synchronous reads from a frozen in-memory view,
// and persists every change through one serialised write chain (persist, then publish). A file that cannot be read
// or validated is renamed aside and the store starts empty; it never makes push misconfigured.

import { readFile as nodeReadFile, rename as nodeRename } from "node:fs/promises";
import { canonicalJson } from "@pulse/web-data/cycle";
import type { AlertActivityState, PushEnvironment } from "@pulse/web-data/wire";

import { log } from "../../log.js";
import {
  writeFileAtomic,
  type AtomicWriteOptions,
  type AtomicWriteResult,
} from "../../mutations/stores/atomic-file.js";
import type { Clock } from "../ids.js";
import { FOLLOWS_FILE_MAX_BYTES, FOLLOW_MAX_PER_DEVICE } from "./constants.js";
import { followsFileSchema } from "./schema.js";

/** One persisted follow: a device's Live Activity for one alert fingerprint. */
export interface FollowRecord {
  /** The following device. */
  readonly deviceId: string;
  /** Alertmanager fingerprint of the followed alert. */
  readonly fingerprint: string;
  /** ActivityKit push token, lowercase hex. Never logged, never returned, never a metric label. */
  readonly activityToken: string;
  /** APNs environment the token belongs to. */
  readonly environment: PushEnvironment;
  /** When the activity started (UTC instant). */
  readonly startedAt: string;
  /** When the follow ends (UTC instant). */
  readonly endsAt: string;
  /** Hash of the last content-state APNs accepted, or null. */
  readonly lastSentHash: string | null;
  /** When that state was accepted, or null. */
  readonly lastSentAt: string | null;
  /** The last content-state APNs accepted, or null before the first successful send. */
  readonly lastState: AlertActivityState | null;
}

/** The on-disk shape of follows.json. */
export interface FollowsFile {
  /** Always 1. */
  readonly formatVersion: 1;
  /** Every follow, in insertion order. */
  readonly follows: readonly FollowRecord[];
}

/** Load outcome. `quarantined`: the file was unreadable/invalid, renamed aside, and the store started empty. */
export type FollowStoreLoadStatus = "ok" | "quarantined";

/** Result of {@link FollowStore.upsert}. */
export type FollowUpsertResult =
  | {
      /** The follow is stored. */
      readonly ok: true;
      /** Whether it was new or replaced an existing follow of the same pair. */
      readonly kind: "created" | "replaced";
      /** The stored record. */
      readonly record: FollowRecord;
    }
  | {
      /** The device already has the maximum number of other follows, or the global bound is reached. */
      readonly ok: false;
      /** Discriminant. */
      readonly kind: "limit";
    }
  | {
      /** The write failed; nothing changed. */
      readonly ok: false;
      /** Discriminant. */
      readonly kind: "write-failed";
    };

/** A key identifying one follow. */
export interface FollowKey {
  /** The following device. */
  readonly deviceId: string;
  /** The followed alert's fingerprint. */
  readonly fingerprint: string;
}

/** The persisted follow registry. Every read is synchronous over the committed in-memory view. */
export interface FollowStore {
  /** Outcome of loading follows.json. */
  readonly loadStatus: FollowStoreLoadStatus;
  /** True after a failed write until the next successful one. */
  readonly writeFailedSticky: boolean;
  /** Every follow, in insertion order (frozen). */
  list(): readonly FollowRecord[];
  /** The device's follows (0–3). */
  forDevice(deviceId: string): readonly FollowRecord[];
  /** One follow, or undefined. */
  get(key: FollowKey): FollowRecord | undefined;
  /**
   * Create or replace the follow for (deviceId, fingerprint). A replace keeps nothing from the old record except
   * position: token, startedAt, endsAt are new and lastSentHash/lastSentAt/lastState reset to null (the new
   * activity has never received a push). Refuses `limit` when the device already has `maxPerDevice` follows for
   * other fingerprints.
   */
  upsert(record: FollowRecord, maxPerDevice: number): Promise<FollowUpsertResult>;
  /** Remove one follow; `not-found` writes nothing. With `expectedToken`, removes only while the token still matches. */
  remove(key: FollowKey, opts?: { readonly expectedToken?: string }): Promise<"removed" | "not-found" | "write-failed">;
  /** Cascade: remove every follow of a device. Returns the count, or write-failed. */
  removeDevice(deviceId: string): Promise<number | "write-failed">;
  /**
   * Record a successful send: set lastState, lastSentHash, lastSentAt — only while the stored token still equals
   * `expectedToken` (a re-PUT between send and commit wins). Returns false when nothing was written.
   */
  markSent(key: FollowKey, expectedToken: string, state: AlertActivityState, hash: string, atIso: string): Promise<boolean>;
  /** Removal listener (used by the scheduler to drop per-follow slots). Returns an idempotent unsubscribe. */
  onRemoved(listener: (key: FollowKey) => void): () => void;
}

/** Dependencies; defaults are production. */
export interface FollowStoreDeps {
  /** Names the quarantine file. */
  readonly clock: Clock;
  /** Device ids present in the registry at load; follows for other ids are pruned. */
  readonly knownDeviceIds: ReadonlySet<string>;
  /** Global bound: FOLLOW_MAX_PER_DEVICE × the configured device cap. */
  readonly maxTotal: number;
  /** Reads the file. ENOENT must reject with an error whose `code` is "ENOENT". Default: node:fs/promises. */
  readonly readFile?: (path: string) => Promise<Uint8Array>;
  /** Default: writeFileAtomic. Tests inject failures here. */
  readonly writeFile?: (path: string, bytes: Uint8Array, options: AtomicWriteOptions) => Promise<AtomicWriteResult>;
  /** Renames a bad file aside. Default: node:fs/promises rename. */
  readonly rename?: (from: string, to: string) => Promise<void>;
}

const STORE_FILE_MODE = 0o600;

type LoadResult =
  | { readonly status: "missing" }
  | { readonly status: "ok"; readonly follows: readonly FollowRecord[] }
  | { readonly status: "bad" };

async function defaultReadFile(path: string): Promise<Uint8Array> {
  return new Uint8Array(await nodeReadFile(path));
}

function errorCode(err: unknown): string | null {
  const code = typeof err === "object" && err !== null ? (err as { code?: unknown }).code : undefined;
  return typeof code === "string" ? code : null;
}

function keyOf(deviceId: string, fingerprint: string): string {
  return `${deviceId}\u0000${fingerprint}`;
}

/** A frozen copy holding exactly the record's fields (nothing extra can reach the strict file schema). */
function freezeRecord(record: FollowRecord): FollowRecord {
  const state = record.lastState;
  const lastState: AlertActivityState | null =
    state === null
      ? null
      : Object.freeze({
          ...state,
          target: state.target === null ? null : Object.freeze({ kind: state.target.kind, id: state.target.id }),
        });
  return Object.freeze({
    deviceId: record.deviceId,
    fingerprint: record.fingerprint,
    activityToken: record.activityToken,
    environment: record.environment,
    startedAt: record.startedAt,
    endsAt: record.endsAt,
    lastSentHash: record.lastSentHash,
    lastSentAt: record.lastSentAt,
    lastState,
  });
}

/** Load-time bounds: unique pairs, at most FOLLOW_MAX_PER_DEVICE per device, total ≤ maxTotal. */
function withinBounds(follows: readonly FollowRecord[], maxTotal: number): boolean {
  if (follows.length > maxTotal) return false;
  const pairs = new Set<string>();
  const perDevice = new Map<string, number>();
  for (const f of follows) {
    const key = keyOf(f.deviceId, f.fingerprint);
    if (pairs.has(key)) return false;
    pairs.add(key);
    const n = (perDevice.get(f.deviceId) ?? 0) + 1;
    if (n > FOLLOW_MAX_PER_DEVICE) return false;
    perDevice.set(f.deviceId, n);
  }
  return true;
}

async function loadFollows(
  path: string,
  read: (path: string) => Promise<Uint8Array>,
  maxTotal: number,
): Promise<LoadResult> {
  let bytes: Uint8Array;
  try {
    bytes = await read(path);
  } catch (err) {
    return errorCode(err) === "ENOENT" ? { status: "missing" } : { status: "bad" };
  }
  if (bytes.byteLength > FOLLOWS_FILE_MAX_BYTES) return { status: "bad" };
  let raw: unknown;
  try {
    raw = JSON.parse(new TextDecoder("utf-8", { fatal: true }).decode(bytes));
  } catch {
    return { status: "bad" };
  }
  const parsed = followsFileSchema.safeParse(raw);
  if (!parsed.success || !withinBounds(parsed.data.follows, maxTotal)) return { status: "bad" };
  return { status: "ok", follows: parsed.data.follows };
}

/**
 * Load `<dataDir>/push/follows.json` and return the store. Never rejects for a file or content problem.
 *
 * @param path - `join(pushDir, FOLLOWS_FILE_NAME)`; its directory exists
 * @param deps - see FollowStoreDeps
 */
export async function createFollowStore(path: string, deps: FollowStoreDeps): Promise<FollowStore> {
  const writeFile = deps.writeFile ?? writeFileAtomic;
  const rename = deps.rename ?? nodeRename;
  const loaded = await loadFollows(path, deps.readFile ?? defaultReadFile, deps.maxTotal);

  let loadStatus: FollowStoreLoadStatus = "ok";
  let initial: readonly FollowRecord[] = [];
  if (loaded.status === "bad") {
    loadStatus = "quarantined";
    try {
      await rename(path, `${path}.corrupt-${deps.clock.nowMs()}`);
      log({ event: "push_follows_corrupt", ok: false, quarantined: true });
    } catch (err) {
      log({ event: "push_follows_corrupt", ok: false, quarantined: false, code: errorCode(err) });
    }
  } else if (loaded.status === "ok") {
    initial = loaded.follows;
  }

  /** What is on disk (or, after a failed prune write, what should be). */
  let committed: readonly FollowRecord[] = Object.freeze(initial.map(freezeRecord));
  let byKey: ReadonlyMap<string, FollowRecord> = new Map();
  let byDevice: ReadonlyMap<string, readonly FollowRecord[]> = new Map();
  let chain: Promise<unknown> = Promise.resolve();
  let sticky = false;
  const listeners: Array<{ readonly fn: (key: FollowKey) => void }> = [];

  function rebuild(): void {
    byKey = new Map(committed.map((f) => [keyOf(f.deviceId, f.fingerprint), f]));
    const devices = new Map<string, FollowRecord[]>();
    for (const f of committed) {
      const list = devices.get(f.deviceId);
      if (list === undefined) devices.set(f.deviceId, [f]);
      else list.push(f);
    }
    for (const list of devices.values()) Object.freeze(list);
    byDevice = devices;
  }
  rebuild();

  function serialize<T>(step: () => Promise<T>): Promise<T> {
    const next = chain.then(step, step);
    chain = next.catch(() => undefined);
    return next;
  }

  /** Persist `follows`; on success make them the committed state. Returns false on a write failure. */
  async function persist(follows: readonly FollowRecord[]): Promise<boolean> {
    const file: FollowsFile = { formatVersion: 1, follows };
    const w = await writeFile(path, canonicalJson(file), { mode: STORE_FILE_MODE });
    if (!w.ok) {
      log({ event: "push_follows_write_failed", ok: false, step: w.step, code: w.code });
      sticky = true;
      return false;
    }
    committed = Object.freeze(follows.slice());
    rebuild();
    if (sticky) {
      sticky = false;
      log({ event: "push_follows_recovered", ok: true });
    }
    return true;
  }

  function publishRemovals(removed: readonly FollowRecord[]): void {
    const current = listeners.slice();
    for (const f of removed) {
      const key: FollowKey = Object.freeze({ deviceId: f.deviceId, fingerprint: f.fingerprint });
      for (const listener of current) {
        try {
          listener.fn(key);
        } catch {
          log({ event: "push_internal_error", ok: false, route: "follows.onRemoved" });
        }
      }
    }
  }

  // Prune follows of devices that are no longer registered, and write the pruned array once.
  const kept = committed.filter((f) => deps.knownDeviceIds.has(f.deviceId));
  const pruned = committed.length - kept.length;
  if (pruned > 0) {
    log({ event: "push_follows_pruned", ok: true, count: pruned });
    if (!(await persist(kept))) {
      // The pruned devices no longer exist, so their follows are dropped from memory anyway; the next successful
      // write persists the pruned array.
      committed = Object.freeze(kept);
      rebuild();
    }
  }

  const store: FollowStore = {
    get loadStatus() {
      return loadStatus;
    },
    get writeFailedSticky() {
      return sticky;
    },
    list: () => committed,
    forDevice: (deviceId) => byDevice.get(deviceId) ?? Object.freeze([]),
    get: (key) => byKey.get(keyOf(key.deviceId, key.fingerprint)),
    upsert(record, maxPerDevice) {
      return serialize(async (): Promise<FollowUpsertResult> => {
        const index = committed.findIndex(
          (f) => f.deviceId === record.deviceId && f.fingerprint === record.fingerprint,
        );
        const others = committed.filter(
          (f) => f.deviceId === record.deviceId && f.fingerprint !== record.fingerprint,
        ).length;
        if (others >= maxPerDevice) return { ok: false, kind: "limit" };
        if (index < 0 && committed.length + 1 > deps.maxTotal) return { ok: false, kind: "limit" };
        const next =
          index < 0
            ? freezeRecord(record)
            : freezeRecord({ ...record, lastSentHash: null, lastSentAt: null, lastState: null });
        const kind = index < 0 ? "created" : "replaced";
        if (index >= 0 && canonicalJsonEqual(committed[index]!, next)) return { ok: true, kind, record: committed[index]! };
        const follows = index < 0 ? [...committed, next] : committed.map((f, i) => (i === index ? next : f));
        if (!(await persist(follows))) return { ok: false, kind: "write-failed" };
        return { ok: true, kind, record: next };
      });
    },
    remove(key, opts) {
      return serialize(async () => {
        const existing = byKey.get(keyOf(key.deviceId, key.fingerprint));
        if (existing === undefined) return "not-found";
        if (opts?.expectedToken !== undefined && existing.activityToken !== opts.expectedToken) return "not-found";
        if (!(await persist(committed.filter((f) => f !== existing)))) return "write-failed";
        publishRemovals([existing]);
        return "removed";
      });
    },
    removeDevice(deviceId) {
      return serialize(async () => {
        const removed = committed.filter((f) => f.deviceId === deviceId);
        if (removed.length === 0) return 0;
        if (!(await persist(committed.filter((f) => f.deviceId !== deviceId)))) return "write-failed";
        publishRemovals(removed);
        return removed.length;
      });
    },
    markSent(key, expectedToken, state, hash, atIso) {
      return serialize(async () => {
        const existing = byKey.get(keyOf(key.deviceId, key.fingerprint));
        if (existing === undefined || existing.activityToken !== expectedToken) return false;
        const next = freezeRecord({ ...existing, lastState: state, lastSentHash: hash, lastSentAt: atIso });
        if (canonicalJsonEqual(existing, next)) return false;
        return persist(committed.map((f) => (f === existing ? next : f)));
      });
    },
    onRemoved(fn) {
      const entry = { fn };
      listeners.push(entry);
      return () => {
        const index = listeners.indexOf(entry);
        if (index >= 0) listeners.splice(index, 1);
      };
    },
  };
  return store;
}

/** Byte-equality of two records' canonical encodings (decides the no-change abort path). */
function canonicalJsonEqual(a: FollowRecord, b: FollowRecord): boolean {
  const x = canonicalJson(a);
  const y = canonicalJson(b);
  if (x.byteLength !== y.byteLength) return false;
  for (let i = 0; i < x.byteLength; i++) if (x[i] !== y[i]) return false;
  return true;
}
