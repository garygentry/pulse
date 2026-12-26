// The follow scheduler: re-diffs every followed alert on each published cycle and on each applied mutation, and
// sends Live Activity updates and ends. Diffs for one follow run strictly one at a time; triggers that arrive while
// a send is in flight collapse into a single pending re-diff carrying the newest state.

import type { CycleState } from "@pulse/web-data/cycle";
import type { AlertActivityState } from "@pulse/web-data/wire";

import { log as defaultLog, type KeyedLogLimiter, type LogEvent } from "../../log.js";
import type { AppliedMutation } from "../../mutations/client-auth.js";
import type { ApnsClient } from "../apns/client.js";
import type { DeliveryMonitor } from "../dispatch/queue.js";
import type { Clock } from "../ids.js";
import type { RegistryStore } from "../registry/store.js";
import type { PushHandlers } from "../routes.js";
import { FOLLOW_END_MAX_ATTEMPTS } from "./constants.js";
import { decideFollow, type NudgeOverlay } from "./differ.js";
import { handleFollow, handleUnfollow, type FollowHandlerDeps } from "./routes.js";
import { sendLiveActivity, type LiveActivitySenderDeps } from "./sender.js";
import type { FollowKey, FollowRecord, FollowStore } from "./store.js";
import type { AckLookup } from "./types.js";

export type { AckLookup } from "./types.js";

/** What createFollowRuntime needs; built once by bootstrap. */
export interface FollowRuntimeDeps {
  /** The persisted follow registry. */
  readonly store: FollowStore;
  /** The device registry, read by the follow handlers and before every diff. */
  readonly registry: RegistryStore;
  /** The shared APNs client. */
  readonly apns: ApnsClient;
  /** Shared delivery bookkeeping (last success, auth latch). */
  readonly monitor: DeliveryMonitor;
  /** The app's bundle id; the sender appends the Live Activity suffix. */
  readonly topic: string;
  /** Time source for decisions and payload timestamps. */
  readonly clock: Clock;
  /** Log sink; defaults to the server's structured `log`. */
  readonly log?: (evt: LogEvent) => void;
  /** Rate limiter for failed-send log lines; defaults to the sender's shared one. */
  readonly logLimiter?: KeyedLogLimiter;
}

/** The follow engine as seen by bootstrap and the push routes. */
export interface FollowRuntime {
  /** The persisted follow registry. */
  readonly store: FollowStore;
  /** PUT and DELETE follow handlers, wired to schedule the first diff. */
  readonly handlers: Pick<PushHandlers, "follow" | "unfollow">;
  /** A cycle was published: re-diff every follow. Synchronous, no I/O, never throws. */
  onCycle(cycle: CycleState): void;
  /** A mutation was applied: re-diff the follows of its fingerprint with an overlay. Never throws. */
  nudge(event: AppliedMutation): void;
  /** Attach (or detach with null) the ack store's lookup used by nudge overlays. */
  attachAckLookup(lookup: AckLookup | null): void;
  /** Attach the source of the latest published cycle (the server runtime). */
  attachRuntime(latestCycle: () => CycleState | null): void;
  /** Number of follows, for the metrics gauge. */
  count(): number;
  /** Resolves once no diff is running or pending. */
  settled(): Promise<void>;
  /** Stop scheduling and wait for in-flight sends. Idempotent. */
  close(): Promise<void>;
}

/** One diff request: the cycle to diff against and an optional nudge overlay. */
interface Trigger {
  readonly cycle: CycleState;
  readonly overlay: NudgeOverlay | null;
}

/** Per-follow serialisation state. */
interface Slot {
  run: Promise<void>;
  pending: Trigger | null;
}

/**
 * What this process knows about one follow's sends beyond the stored record. It holds for one activity token in one
 * environment, and every PUT of the follow starts afresh.
 */
interface SendMemory {
  readonly activityToken: string;
  readonly environment: FollowRecord["environment"];
  /** The last accepted state, kept only while it could not be saved to the store. */
  readonly unsaved: { readonly state: AlertActivityState; readonly hash: string; readonly atIso: string } | null;
  /** Hash of a state APNs refused permanently; sending it again cannot succeed. */
  readonly refusedHash: string | null;
  /** Failed `end` attempts so far. */
  readonly endAttempts: number;
  /** Set once nothing more may be sent; only the follow's removal is still owed. The value is the removal reason. */
  readonly over: string | null;
}

/** A silence Pulse just created, until a cycle that read Alertmanager after `atMs` publishes. */
interface CreatedSilence {
  readonly id: string;
  readonly endsAt: string;
  readonly atMs: number;
}

/** Mutations that change what a follow shows. */
const NUDGE_ACTIONS: ReadonlySet<string> = new Set(["ack.set", "ack.remove", "silence.create"]);

function slotKey(key: FollowKey): string {
  return `${key.deviceId}|${key.fingerprint}`;
}

/** -1, 0 or 1: is `a` older than, the same as, or newer than `b`. A different generation is a restart: newer. */
function compareCycles(a: CycleState, b: CycleState): number {
  if (a === b) return 0;
  const oa = a.observation;
  const ob = b.observation;
  if (oa.generation !== ob.generation) return 1;
  return Math.sign(oa.seq - ob.seq);
}

/** True when the cycle's alerts and silences were both read after `atMs`, so they reflect a write made then. */
function readAfter(cycle: CycleState, atMs: number): boolean {
  const sources = cycle.observation.sources;
  return [sources["alertmanager-alerts"], sources["alertmanager-silences"]].every(
    (s) => s.lastSuccess !== null && Date.parse(s.lastSuccess) > atMs,
  );
}

/** Collapse an incoming trigger into the pending one: the newer cycle wins; for the same cycle the newest overlay. */
function merge(pending: Trigger | null, incoming: Trigger): Trigger {
  if (pending === null) return incoming;
  const order = compareCycles(incoming.cycle, pending.cycle);
  if (order > 0) return incoming;
  if (order < 0) return pending;
  return incoming.overlay !== null ? incoming : pending;
}

/**
 * Cascade device removals to follows: whenever the registry removes a device, for any reason (revoked, self,
 * expired, dead-token, superseded), every follow of that device is removed. A throw, a rejection or a failed write
 * is logged as push_internal_error and never reaches the registry; the scheduler then removes the follows itself.
 *
 * @param registry - The device registry whose removals are observed.
 * @param follows - The follow store the device's follows are removed from.
 * @param log - Log sink; defaults to the server's structured `log`.
 * @returns The registry unsubscribe.
 */
export function bindFollowCascade(
  registry: Pick<RegistryStore, "onRemoved">,
  follows: Pick<FollowStore, "removeDevice">,
  log: (evt: LogEvent) => void = defaultLog,
): () => void {
  const failed = (): void => log({ event: "push_internal_error", ok: false, route: "follows.onRemoved" });
  return registry.onRemoved((id) => {
    try {
      follows.removeDevice(id).then((outcome) => {
        if (outcome === "write-failed") failed();
      }, failed);
    } catch {
      failed();
    }
  });
}

/**
 * Create the follow scheduler over an already-loaded store.
 *
 * @param deps - Stores, APNs client, monitor, topic and clock.
 * @returns The FollowRuntime.
 */
export function createFollowRuntime(deps: FollowRuntimeDeps): FollowRuntime {
  const { store, clock } = deps;
  const emit = deps.log ?? defaultLog;
  const sender: LiveActivitySenderDeps = {
    apns: deps.apns,
    monitor: deps.monitor,
    topic: deps.topic,
    ...(deps.log !== undefined ? { log: deps.log } : {}),
    ...(deps.logLimiter !== undefined ? { logLimiter: deps.logLimiter } : {}),
  };

  const slots = new Map<string, Slot>();
  /** By slot key; entries exist only for stored follows. */
  const sendMemory = new Map<string, SendMemory>();
  /** By fingerprint; entries exist only for followed alerts. */
  const createdSilences = new Map<string, CreatedSilence>();
  let ackLookup: AckLookup | null = null;
  let runtimeCycle: (() => CycleState | null) | null = null;
  let lastCycle: CycleState | null = null;
  let closed = false;
  let closing: Promise<void> | null = null;

  const latest = (): CycleState | null => {
    const fromRuntime = runtimeCycle?.() ?? null;
    return fromRuntime ?? lastCycle;
  };

  const unsubscribe = store.onRemoved((key) => {
    const k = slotKey(key);
    const slot = slots.get(k);
    if (slot !== undefined) slot.pending = null;
    sendMemory.delete(k);
    if (!store.list().some((f) => f.fingerprint === key.fingerprint)) createdSilences.delete(key.fingerprint);
  });

  /** What is remembered about this follow's current token, if anything. */
  function recall(follow: FollowRecord): SendMemory | undefined {
    const m = sendMemory.get(slotKey(follow));
    return m?.activityToken === follow.activityToken && m.environment === follow.environment ? m : undefined;
  }

  /** Update the memory of a follow, unless it was removed or given another token while its push was in flight. */
  function remember(follow: FollowRecord, patch: Partial<Omit<SendMemory, "activityToken" | "environment">>): void {
    const { activityToken, environment } = follow;
    if (store.get(follow)?.activityToken !== activityToken) return;
    const base = recall(follow) ?? { activityToken, environment, unsaved: null, refusedHash: null, endAttempts: 0, over: null };
    sendMemory.set(slotKey(follow), { ...base, ...patch });
  }

  /** The trigger's overlay, plus a created silence the trigger's cycle was read too early to show. */
  function overlayFor(fingerprint: string, t: Trigger, nowMs: number): NudgeOverlay | null {
    const silence = createdSilences.get(fingerprint);
    if (silence === undefined || Date.parse(silence.endsAt) <= nowMs || readAfter(t.cycle, silence.atMs)) return t.overlay;
    return { ack: t.overlay?.ack, silence };
  }

  /** Remember a created silence. Of several, the one that ends last is what the activity shows. */
  function holdSilence(fingerprint: string, silence: { readonly id: string; readonly endsAt: string }): void {
    const held = createdSilences.get(fingerprint);
    const last = held !== undefined && Date.parse(held.endsAt) > Date.parse(silence.endsAt) ? held : silence;
    createdSilences.set(fingerprint, { id: last.id, endsAt: last.endsAt, atMs: clock.nowMs() });
  }

  async function remove(follow: FollowRecord, reason: string): Promise<void> {
    const key: FollowKey = { deviceId: follow.deviceId, fingerprint: follow.fingerprint };
    const outcome = await store.remove(key, { expectedToken: follow.activityToken });
    if (outcome === "removed") {
      emit({ event: "push_follow_removed", ok: true, deviceId: follow.deviceId, fingerprint: follow.fingerprint, reason });
    }
  }

  /** Remove a follow that must get no more pushes. If the write fails, the next diff retries only the removal. */
  async function finish(follow: FollowRecord, reason: string): Promise<void> {
    remember(follow, { over: reason });
    await remove(follow, reason);
  }

  /** Diff one follow against one trigger and act on the decision. */
  async function diffOnce(key: FollowKey, trigger: Trigger): Promise<void> {
    const stored = store.get(key);
    if (stored === undefined) return;
    // The removal cascade can fail to write; a device that is gone must get nothing more.
    if (deps.registry.get(key.deviceId) === undefined) {
      await remove(stored, "device-removed");
      return;
    }
    const memory = recall(stored);
    if (memory !== undefined && memory.over !== null) {
      await remove(stored, memory.over);
      return;
    }
    const unsaved = memory?.unsaved ?? null;
    const follow: FollowRecord =
      unsaved === null
        ? stored
        : { ...stored, lastState: unsaved.state, lastSentHash: unsaved.hash, lastSentAt: unsaved.atIso };
    const nowMs = clock.nowMs();
    const decision = decideFollow(follow, trigger.cycle, overlayFor(key.fingerprint, trigger, nowMs), nowMs);

    switch (decision.kind) {
      case "none":
      case "skip":
        return;
      case "drop":
        await remove(follow, "dropped");
        return;
      case "update": {
        if (memory?.refusedHash === decision.hash) return;
        const res = await sendLiveActivity(sender, follow, "update", decision.state, decision.priority, nowMs);
        if (res.outcome === "sent" && res.sentState !== null) {
          // The hash is of the decided state: one that had to be shortened to fit would otherwise never match again.
          const sent = { state: res.sentState, hash: decision.hash, atIso: new Date(nowMs).toISOString() };
          remember(follow, { unsaved: sent, refusedHash: null, endAttempts: 0 });
          if (await store.markSent(key, follow.activityToken, sent.state, sent.hash, sent.atIso)) {
            sendMemory.delete(slotKey(key));
          }
        } else if (res.outcome === "dead_token") {
          await finish(follow, "dead-token");
        } else if (res.permanent) {
          remember(follow, { refusedHash: decision.hash });
        }
        return;
      }
      case "end": {
        const res = await sendLiveActivity(sender, follow, "end", decision.state, "10", nowMs, decision.why);
        if (res.outcome === "sent") {
          await finish(follow, decision.why);
        } else if (res.outcome === "dead_token") {
          await finish(follow, "dead-token");
        } else {
          const endAttempts = (memory?.endAttempts ?? 0) + 1;
          remember(follow, { endAttempts });
          if (res.permanent || endAttempts >= FOLLOW_END_MAX_ATTEMPTS) await finish(follow, "end-failed");
        }
        return;
      }
    }
  }

  async function runSlot(key: FollowKey, slot: Slot, first: Trigger): Promise<void> {
    let trigger: Trigger | null = first;
    try {
      while (trigger !== null && !closed) {
        await diffOnce(key, trigger);
        trigger = slot.pending;
        slot.pending = null;
      }
    } catch {
      emit({ event: "push_internal_error", ok: false, route: "follows.diff" });
    } finally {
      slots.delete(slotKey(key));
    }
  }

  function trigger(key: FollowKey, t: Trigger): void {
    if (closed) return;
    const k = slotKey(key);
    const existing = slots.get(k);
    if (existing !== undefined) {
      existing.pending = merge(existing.pending, t);
      return;
    }
    const slot: Slot = { run: Promise.resolve(), pending: null };
    slots.set(k, slot);
    slot.run = runSlot(key, slot, t);
  }

  async function settled(): Promise<void> {
    while (slots.size > 0) {
      await Promise.all([...slots.values()].map((s) => s.run));
    }
  }

  const hdeps: FollowHandlerDeps = {
    follows: store,
    registry: deps.registry,
    clock,
    latestCycle: latest,
    schedule: (key) => {
      sendMemory.delete(slotKey(key)); // a PUT always earns a first push, even with the token it had
      const c = latest();
      if (c !== null) trigger(key, { cycle: c, overlay: null });
    },
  };

  return {
    store,
    handlers: {
      follow: (deviceId, fingerprint, body) => handleFollow(hdeps, deviceId, fingerprint, body),
      unfollow: (deviceId, fingerprint) => handleUnfollow(hdeps, deviceId, fingerprint),
    },
    onCycle(cycle) {
      try {
        lastCycle = cycle;
        if (closed) return;
        const nowMs = clock.nowMs();
        for (const [fingerprint, silence] of createdSilences) {
          if (Date.parse(silence.endsAt) <= nowMs || readAfter(cycle, silence.atMs)) createdSilences.delete(fingerprint);
        }
        for (const f of store.list()) trigger(f, { cycle, overlay: null });
      } catch {
        emit({ event: "push_internal_error", ok: false, route: "follows.diff" });
      }
    },
    nudge(event) {
      try {
        const fingerprint = event.fingerprint;
        if (closed || fingerprint === null || !NUDGE_ACTIONS.has(event.action)) return;
        const cycle = latest();
        if (cycle === null) return;
        const followers = store.list().filter((f) => f.fingerprint === fingerprint);
        if (followers.length === 0) return;
        if (event.silence !== null) holdSilence(fingerprint, event.silence);
        const overlay: NudgeOverlay = {
          ack: ackLookup === null ? undefined : (ackLookup(fingerprint) ?? null),
          silence: null, // each diff adds the held silence itself, so later triggers keep it too
        };
        for (const f of followers) trigger(f, { cycle, overlay });
      } catch {
        emit({ event: "push_internal_error", ok: false, route: "follows.diff" });
      }
    },
    attachAckLookup(lookup) {
      ackLookup = lookup;
    },
    attachRuntime(latestCycle) {
      runtimeCycle = latestCycle;
    },
    count: () => store.list().length,
    settled,
    close() {
      if (closing === null) {
        closed = true;
        unsubscribe();
        closing = settled();
      }
      return closing;
    },
  };
}
