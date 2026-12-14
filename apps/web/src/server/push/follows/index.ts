// The follow scheduler: re-diffs every followed alert on each published cycle and on each applied mutation, and
// sends Live Activity updates and ends. Diffs for one follow run strictly one at a time; triggers that arrive while
// a send is in flight collapse into a single pending re-diff carrying the newest state.

import type { CycleState } from "@pulse/web-data/cycle";

import { log as defaultLog, type KeyedLogLimiter, type LogEvent } from "../../log.js";
import type { AppliedMutation } from "../../mutations/client-auth.js";
import type { ApnsClient } from "../apns/client.js";
import type { DeliveryMonitor } from "../dispatch/queue.js";
import type { Clock } from "../ids.js";
import type { RegistryStore } from "../registry/store.js";
import type { PushHandlers } from "../routes.js";
import { FOLLOW_END_MAX_ATTEMPTS } from "./constants.js";
import { activityStateHash, decideFollow, type NudgeOverlay } from "./differ.js";
import { handleFollow, handleUnfollow, type FollowHandlerDeps } from "./routes.js";
import { sendLiveActivity, type LiveActivitySenderDeps } from "./sender.js";
import type { FollowKey, FollowRecord, FollowStore } from "./store.js";
import type { AckLookup } from "./types.js";

export type { AckLookup } from "./types.js";

/** What createFollowRuntime needs; built once by bootstrap. */
export interface FollowRuntimeDeps {
  /** The persisted follow registry. */
  readonly store: FollowStore;
  /** The device registry, read by the follow handlers. */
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
 * expired, dead-token, superseded), every follow of that device is removed. A throw or rejection is logged as
 * push_internal_error and never reaches the registry.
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
      follows.removeDevice(id).catch(failed);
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
  const endAttempts = new Map<string, number>();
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
    endAttempts.delete(k);
  });

  async function remove(follow: FollowRecord, reason: string): Promise<void> {
    const key: FollowKey = { deviceId: follow.deviceId, fingerprint: follow.fingerprint };
    const outcome = await store.remove(key, { expectedToken: follow.activityToken });
    if (outcome === "removed") {
      emit({ event: "push_follow_removed", ok: true, deviceId: follow.deviceId, fingerprint: follow.fingerprint, reason });
    }
  }

  /** Diff one follow against one trigger and act on the decision. */
  async function diffOnce(key: FollowKey, trigger: Trigger): Promise<void> {
    const follow = store.get(key);
    if (follow === undefined) return;
    const nowMs = clock.nowMs();
    const decision = decideFollow(follow, trigger.cycle, trigger.overlay, nowMs);
    const k = slotKey(key);

    switch (decision.kind) {
      case "none":
      case "skip":
        return;
      case "drop":
        await remove(follow, "dropped");
        return;
      case "update": {
        const res = await sendLiveActivity(sender, follow, "update", decision.state, decision.priority, nowMs);
        if (res.outcome === "sent" && res.sentState !== null) {
          const sent = res.sentState;
          await store.markSent(key, follow.activityToken, sent, activityStateHash(sent), new Date(nowMs).toISOString());
        } else if (res.outcome === "dead_token") {
          await remove(follow, "dead-token");
        }
        return;
      }
      case "end": {
        const res = await sendLiveActivity(sender, follow, "end", decision.state, "10", nowMs);
        if (res.outcome === "sent") {
          await remove(follow, decision.why);
        } else if (res.outcome === "dead_token") {
          await remove(follow, "dead-token");
        } else if (res.permanent) {
          await remove(follow, "end-failed");
        } else {
          const attempts = (endAttempts.get(k) ?? 0) + 1;
          endAttempts.set(k, attempts);
          if (attempts >= FOLLOW_END_MAX_ATTEMPTS) await remove(follow, "end-failed");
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
        const overlay: NudgeOverlay = {
          ack: ackLookup === null ? undefined : (ackLookup(fingerprint) ?? null),
          silence: event.action === "silence.create" ? event.silence : null,
        };
        for (const f of store.list()) {
          if (f.fingerprint === fingerprint) trigger(f, { cycle, overlay });
        }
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
