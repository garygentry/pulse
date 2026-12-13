# Architecture

This document covers how iOS Notifications is put together: how the code is split across modules, how start-up finds an existing pairing, how every push-state change runs through one serial lane and a pure reducer, how pairing and registration work, how a delivered notification reaches a screen, and how status, secrets and server removal are handled. For the public surface, see [API Reference](./api-reference.md). For wiring the module into the app, see [Integration Guide](./guides/integration.md). For an overview, see [README](./README.md).

## System Overview

```mermaid
graph LR
  App[Pulse app target] --> Entry[NotificationsEntryPoint]
  App --> Notif[Notifications]
  Entry --> Notif
  Notif --> Core[NotificationsCore]
  Notif --> Shell[AppShell]
  Notif --> CS[ConnectionStore]
  Notif --> Mon[Monitoring]
  Notif --> Onb[Onboarding]
  Core --> PK[PulseKit Push/]
  CS --> PK
```

| Layer | Responsibility |
|---|---|
| `PulseKit` `Push/` | Wire models (`PairingRedeemRequest`, `DeviceRegistrationRequest`, `NotificationPreferences`, `DeviceID`, `PushPayload`), `PushLimits`, the redacted `DeviceCredential`, and the three client calls `redeemPairing`, `putDevice` and `deleteDevice` |
| `NotificationsCore` | Pure logic with no I/O and no clock: `RegistrationMachine`, `StatusResolver`, `PushEpochLog`, `RefusalMapping`, `PayloadInterpreter`, `BadgeCount`, `DisplayName` |
| `Notifications` | The runtime: `NotificationsModule`, `NotificationsCoordinator`, `PushController` and its `PushLane`, `PairingFlow`, `TapRouter` and `PendingResponseBuffer`, `BadgeController`, `BackgroundRefresh`, `PairingStore`, `PushDefaultsStore`, `DeviceIdentityProvider`, the `NotificationsPlatform` seams, `PushRemovalParticipant` and the views |
| App target (`apps/ios/Pulse/`) | `PulseAppDelegate` forwards launch, APNs and background callbacks to `NotificationsEntryPoint.shared`. `AppEnvironment` (in `AppComposition.swift`) installs the module, fills the entry point and forwards scene phases |

`NotificationsCore` lives in the `PulseKit` package, so it builds for macOS and runs under `swift test` on the host. Every rule that decides something (which transition a pairing makes, which status wins, which server a delivered notification belongs to, what a refusal means, what the badge should say) is a static function or value type there. The `Notifications` module executes those decisions and owns all I/O.

Within the runtime, the collaborators relate like this:

```mermaid
graph TD
  Coord[NotificationsCoordinator] --> Ctrl[PushController]
  Coord --> Flow[PairingFlow]
  Coord --> Tap[TapRouter]
  Coord --> Badge[BadgeController]
  Coord --> BG[BackgroundRefresh]
  Coord --> Ident[DeviceIdentityProvider]
  Flow -->|PairingLane| Ctrl
  Ctrl --> Lane[PushLane]
  Ctrl --> RM[RegistrationMachine.reduce]
  Ctrl --> PS[PairingStore: Keychain attachments]
  Ctrl --> PDS[PushDefaultsStore: UserDefaults]
  Removal[PushRemovalParticipant] --> Ctrl
  Buffer[PendingResponseBuffer] --> Coord
  Delegate[NotificationDelegate] --> Buffer
```

`PushController` is the only writer of push state. The coordinator reads that state, forwards operator actions to it, and owns the start-up order. `PairingFlow` reaches the controller only through the `PairingLane` protocol (`pushServer`, `waitUntilStarted()`, `enqueue(_:)`).

## Composition

`AppEnvironment.make()` calls `NotificationsModule.install(store:onboarding:router:monitoring:notices:otherModalPresented:platform:)` once, after the monitoring module is installed. `install` performs no network or Keychain I/O and runs no job. It reads the push defaults once, starts the idle lane worker, and:

1. builds `PairingStore` over the store's attachments, `PushDefaultsStore`, `DeviceIdentityProvider`, `BackgroundRefresh`, `PushController`, `PairingFlow`, `CategoryRegistrar`, `TapRouter`, `BadgeController` and the `NotificationsCoordinator`;
2. binds the controller's `Hooks` (`changed`, `published`, `cleanUp`, `permissionObserved`, `isForeground`, `postRemovedNotice`) to the coordinator and the identity provider through weak references;
3. attaches the coordinator as the registrar's APNs token sink;
4. registers `PushRemovalParticipant` with the store;
5. attaches the pairing flow to onboarding's link-parameter broker, claiming the `pair` parameter;
6. arms capability observation.

The app then fills `NotificationsEntryPoint.shared` with the coordinator, registers the Settings section with the coordinator's `settingsIndicator`, routes connect links through `yieldPairing(then:)` so an open pairing sheet comes down first, and installs the payload sheet's presentation gate. `AppEnvironment.start()` loads saved servers, then awaits `notifications.start()`. Scene phases go to the store, then Monitoring, then Notifications.

### Before the object graph exists

`PulseAppDelegate` runs before `AppEnvironment.make()`. From the first line of `didFinishLaunching`, `NotificationsEntryPoint.shared` owns the `NotificationDelegate` (the notification center holds its delegate weakly) and the `PendingResponseBuffer`. `applicationDidFinishLaunching(registerForRemoteNotifications:)` does four things, in this order, before launch returns:

1. sets the center delegate, so a cold-launch tap is not lost;
2. registers the background task launch handler, which `BGTaskScheduler` requires before launch ends;
3. sets the four base categories with no actions;
4. calls `registerForRemoteNotifications` when the persisted epoch log's last entry names a server. It reads only `UserDefaults`, never the Keychain.

An APNs token, an APNs failure or a background launch that arrives before `fill` is kept (latest only) and handed over when the coordinator is filled. Filling the box twice with different coordinators logs `push.entry.refill` at fault level and is ignored.

## Start-up

`NotificationsCoordinator.start()` is idempotent: a second caller awaits the first run. It never throws. Keychain failures surface as an unreadable server or a storage fault.

```mermaid
sequenceDiagram
  participant App as AppEnvironment.start()
  participant Coord as NotificationsCoordinator
  participant PS as PairingStore
  participant Ctrl as PushController
  participant Buf as PendingResponseBuffer
  App->>Coord: start()
  Coord->>Coord: wait for store.isLoaded (≤ storeLoadBound)
  Coord->>PS: locate(in: store.servers)
  Coord->>Coord: seed epoch log, reconcile leftover
  Coord->>Ctrl: lane: deleteLeftovers (orphans, leftovers)
  Coord->>Ctrl: lane.run: .located(key, suspended:)
  Coord->>Ctrl: markStarted()
  Coord->>Coord: permission, notices, APNs, capabilities
  Coord->>Coord: isStarted = true, refreshIdentity()
  Coord->>Buf: deliveryDidStart(): categories, badge, markReady()
  Coord->>Coord: run a pending activation
```

1. **Bounded store wait.** If the saved list is not loaded yet, start-up waits for `store.isLoaded` for at most `storeLoadBound` (5 s). On timeout it logs `push.store.fault op=locate.timeout` and carries on with whatever list exists.
2. **Locate.** `PushDefaultsStore.reload()` picks up defaults written after install (a Debug seed), then `PairingStore.locate(in:)` walks the saved servers. A server with a credential and a readable record is a candidate. A credential with no readable record, or a credential that fails its pattern, is an orphan. A credential read that throws marks the server unreadable. Two candidates should never happen; if they do, the newest `registeredAt` wins, ties keep the earlier server, the others are deleted locally with no network call, and `push.locate.duplicate` is logged at fault level.
3. **Seed and reconcile.** After a reinstall, `UserDefaults` is gone but the Keychain pairing survives. `PushEpochLog.seeded` turns an empty log with a located server into `[{server, .distantPast}]`, so every delivered notification attributes to it. If the log was not empty and its last entry does not name the located server, the pairing outlived its epoch (push ended but the attachments survived). Start-up logs `reconcile.leftover`, treats the pairing as a leftover and does not adopt it.
4. **Leftover clean-up.** Orphans and leftovers go to one lane job, `deleteLeftovers`: a best-effort `DELETE` when the credential is readable and the server is saved, then the attachments are deleted. It is logged through `push.unregister.outcome cause=reconcile` and never surfaced.
5. **Adopt.** The located pairing is dispatched as `.located(key, suspended:)` on the lane, then `markStarted()` releases every `waitUntilStarted()` caller (the pairing flow's readiness wait).
6. **Permission, notices, APNs, capabilities.** The permission snapshot is read. Notices live in memory, so a pending removed notice and every persisted warning are posted again. With a push server, start-up asks for the APNs token and, if a token arrived before start-up and differs from the confirmed one, requests a `.tokenChanged` refresh. The current capability sample is applied.
7. **Readiness.** `isStarted` is set and the status and identity are evaluated.
8. **Delivery.** `deliveryDidStart()` applies the categories, starts the badge, calls `markReady()` on the response buffer (releasing a held tap with attribution), and attributes a payload sheet that was shown without attribution.
9. **Early activation.** A `sceneBecameActive()` that arrived before start-up finished only set `pendingActivation`. Its body runs now.

In Debug builds, `NotificationsPlatform.debugStartDelay` sleeps before step 5, so tests can let the tap readiness hold expire and a pair link arrive before readiness.

### Re-locating at activation

A Keychain read can fail at launch, for example before first unlock. Those servers are kept in `locateUnreadable`. Every `sceneBecameActive()` with a non-empty set calls `relocate()`. That repeats the locate, seed and leftover check. When push is still off and a pairing is now readable, it dispatches `.located` on the lane, asks for the APNs token and re-evaluates the identity. A pairing found while push is already on is not adopted.

## The Push Lane

### `PushLane`

A FIFO queue of main-actor jobs, run strictly one at a time. It uses the same pattern as ConnectionStore's internal serial lane: an `AsyncStream` of jobs consumed by one worker task, with a synchronous `enqueue`, so two calls made in sequence on the main actor run in that order.

- `enqueue(_:)` returns at once. `run(_:)` enqueues and awaits the job's result. `drain()` waits for every job enqueued before it.
- Once a job starts it runs to the end, even if the task that enqueued it is cancelled. Only `cancelCurrent()` cancels a job, and only the running one. Background expiration uses it.

Push state changes in exactly three places: a lane job, `applyPreferences` (synchronous, never queued), and the removal fence. Each Keychain record read-modify-write (`mutateRecord`) is one synchronous main-actor segment, so two writers never interleave inside a record update.

`PushOperation` names the lane jobs: `redeem`, `refresh`, `setPreferences`, `revoked`, `capabilityChanged`, `tokenChanged` and `turnOff`. `setPreferences` and `tokenChanged` are applied synchronously and only request a refresh. Removal is deliberately not an operation, so it never waits behind a `PUT`. A job returns `PushOperationResult`: `.redeem(RedeemReport)`, `.completed`, or `.dropped(PushDropReason)`, where the reason is `tokenWithdrawn`, `pushServerChanged` or `serverRemoved`.

### `RegistrationMachine`

`RegistrationMachine.reduce(_:_:)` is a pure reducer from `(PushState, PushEvent)` to `(PushState, [PushEffect])`. It reads no clock and performs no I/O.

`PushState` carries the push server (`server`), a wrapping `generation`, and a `phase`:

```mermaid
stateDiagram-v2
  [*] --> off
  off --> redeeming: redeemRequested
  redeeming --> redeeming: oldReleased (repair / move → fresh)
  redeeming --> registering: redeemFinished(.redeemed)
  redeeming --> off: redeemFinished(failure)
  registered --> registering: refreshRequested
  registering --> registered: registrationFinished(.ok / .transient)
  registering --> suspended: capabilityLost / capabilityChanged(false)
  registered --> suspended: capabilityChanged(false)
  suspended --> registering: capabilityChanged(true)
  registering --> off: revoked
  suspended --> off: revoked
  registered --> off: turnOffRequested → unregisterFinished
  registered --> off: removalPrepared
```

- `.off` with a non-nil `server` means a turn-off is in progress. During `.redeeming`, `server` is the redemption target.
- `generation` increments whenever the push server changes, and on a re-pair (a new pairing for the same server). `transition` is the one place `server` changes.
- `.located` applies only while the machine is idle (`registered`, `suspended`, or `off` with no turn-off in progress).
- `redeemRequested` is dropped while a redemption or a turn-off is in progress, and when its mode no longer matches `pairingMode(for:current:)`.

`PushEffect` cases are `unregister`, `deleteAttachments`, `appendEpoch`, `cleanUp`, `redeem`, `register`, `recordWarning`, `postRemovedNotice`, `publish` and `setSuspended`. The reducer returns them in execution order:

- release before acquire: `unregister` and `deleteAttachments` come before any `redeem`;
- `appendEpoch(nil)` comes before `cleanUp`;
- `recordWarning` follows the local release;
- `publish` follows once the state settles;
- network acquisition (`redeem`, `register`) comes last.

Every "push ends for this server" sequence shares one tail, `release(_:unregisterSucceeded:)`: `deleteAttachments`, `appendEpoch(nil)`, `cleanUp`, and `recordWarning` when the unregister failed.

### Dispatch, generations and tickets

`PushController.dispatch(_:ticket:op:assumingPhase:redeem:)` reduces an event, executes its effects in order, and feeds the result event of `unregister`, `redeem` and `register` back into the reducer until none remain. A job captures a `Ticket` (the generation) at entry. Dispatch checks the ticket before each event and after each effect. When the machine's own transition bumps the generation, the job adopts the new one. When something else bumped it, the job logs `push.generation.drop op=<op>` and stops without writing anything.

The reducer never drops events by generation itself. Staleness is the caller's decision, which keeps the reducer total and testable over any event sequence.

Two more entry checks back the fence. A job whose push server is in `removing` drops at entry with `.serverRemoved`. A redeem job checks that the server is still saved and not pending removal, and that its confirmed mode still matches the located push server (`.dropped(.pushServerChanged)` otherwise), before it takes the token.

A refusal seen outside a `PUT` (`PushOperation.revoked`) is reduced with `assumingPhase: .suspended`, so it runs the same release sequence as a refusal during registration.

## Pairing

### The flow

`PairingFlow` owns the `pair` link claim and at most one running attempt (`PairingRun`). The broker handler reveals the parameter once through `SecretParameter.revealForRedemption()`, checks it against `PushLimits.isPairToken`, and wraps it in a `PairingTokenBox`. An invalid value logs `push.pair.outcome … outcome=invalidToken` with no sheet. A valid one logs `push.pair.claimed`.

A run moves through `PairingStep`:

| Step | What the run waits for |
|---|---|
| `awaitingReadiness` | `waitUntilStarted()` for at most `readinessBound` (10 s), then no other app modal, then `presentationSettle` (500 ms) so the other sheet finishes dismissing |
| `checkingCapability` | Synchronous: the server is saved and its handshake does not rule out `push` |
| `confirming(mode)` | The operator confirms (with a display name) or declines |
| `requestingPermission(mode)` | The system prompt, asked once when authorisation is `notDetermined` or `provisional` |
| `permissionGuidance` | The guidance is on screen; the token is already discarded |
| `redeeming(mode)` | The redeem job is queued or running on the lane |
| `showingResult(end)` | The result is on screen |
| `finished(end)` | Terminal |

After permission the flow re-checks the server, the capability and the mode. If the relationship changed, it returns to the confirmation, unless the old push server simply went away (now `.fresh`), in which case the operator's consent still holds. A `.dropped(.pushServerChanged)` from the lane also loops back, and in that case the token stays held for the re-classification.

A new token that arrives during an uncommitted run supersedes it. A run is committed once the lane has taken its token, and a committed redemption cannot be withdrawn: the newest token waits in `queued` and starts when the run finishes, and an older queued token is discarded at once. `yield(then:)` takes the sheet down before another connect link is shown. An uncommitted run is superseded, and a committed one continues headless, its outcome logged but not presented. If the sheet reports no dismissal within `dismissFallback` (1 s), the continuation runs anyway.

Every run ends in one `PairingFlowEnd`: `invalidToken`, `superseded`, `notReady`, `serverRemoved`, `notSetUpPrecheck`, `declined`, `permissionDenied`, or `redeem(RedeemOutcome, registration:)`. Each is logged once as `push.pair.outcome`, at info level for `redeemed`, `declined`, `superseded` and `invalidToken` and at error level for the rest. The redeem-and-register span is wrapped in the `pairEnable` signpost.

### Modes

`RegistrationMachine.pairingMode(for:current:)` classifies the incoming server against the located push server. `PairingFlow.mode(for:pushServer:)` uses the same rule, because the reducer drops a request whose mode disagrees with its own.

| Mode | When | Effects of `redeemRequested` |
|---|---|---|
| `.fresh` | No push server | `redeem(target)` |
| `.repair` | Same server | New pairing (generation bumps); `unregister(target)` first |
| `.move(from:)` | Another server | `unregister(from)` first |

For re-pair and move, the old registration's `DELETE` ends with `.oldReleased(unregisterSucceeded:)`. The reducer then runs the release tail on the old server, publishes `.moved(from: old, to: nil)` and emits `redeem(target)`, with the phase now `.redeeming(.fresh)`. The old pairing is gone before the new one is acquired, so a device is never paired with two servers. The cost is that a failed redemption after a re-pair or move leaves push off, and the result names the released server.

### Redeem outcomes

The `.redeem` effect makes one `POST /api/push/pairings/redeem` to the target server's own address, with no retry. `RefusalMapping.redeemOutcome` maps errors by contract **code**, never by HTTP status:

| `RedeemOutcome` | Cause | Machine |
|---|---|---|
| `redeemed` | Credential and record stored | `.registering`; `appendEpoch(target)`, `publish(.enabled)`, `register(.redeemed)` |
| `tokenRefused` | 403 `PAIRING_REFUSED` (invalid, expired or used) | `.off` |
| `capReached` | 409 `DEVICE_CAP_REACHED` | `.off` |
| `rateLimited` | 429 `RATE_LIMITED` | `.off` |
| `pushUnavailable` | 503 `PUSH_UNAVAILABLE` | `.off` |
| `notSetUp` | 405 `METHOD_NOT_ALLOWED` | `.off` |
| `unreachable` | No route | `.off` |
| `timedOut` | Timeout or cancellation (the server may have recorded the phone) | `.off` |
| `serverError` | Anything else, including decoding | `.off` |
| `storageFailed` | The Keychain write failed | `.off`; `unregister(target)`, `deleteAttachments(target)` |

After a successful response the job checks its ticket again. If a removal fenced it while the request was out, or the server is gone or pending removal, the new credential is handed back with a best-effort `DELETE` and nothing is stored. `PairingStore.saveNewPairing` writes the credential, then the record. If the record write fails, the credential is removed before the error is rethrown, so a credential never exists without its record. A successful redeem also clears any pending removed notice.

## Registration Refresh

### One `PUT`

`register(reason)` runs `executeRegister`, which sends one `PUT /api/push/device` with the latest values, read at send time:

1. The credential and record are read fresh from the Keychain. A failed read records `storage`.
2. Without an APNs token in memory, it asks the system to register and waits `Timing.apnsTokenWait` (5 s) through `TokenWaiter`. No token records `apnsUnavailable`.
3. `lastRefreshAttemptAt` is recorded.
4. The request goes to the push server's own base URL through `store.makeClient(for:)`, never the active server's client, with `Timing.pushWriteTimeout` (10 s).
5. On 200, the record stores the echoed preferences as `confirmedPreferences`, the sent token as `confirmedApnsTokenHex`, the confirmed environment (an unknown environment sets `needsRefresh`), `registeredAt` (first time only) and `lastRefreshAt`. It clears `lastError` and `lastRefreshFailed`, and the next background refresh is scheduled.
6. `RefusalMapping.registrationOutcome` maps a failure. Only a Pulse envelope with `UNAUTHORIZED` is `.revoked`, so a bare 401 from a proxy stays transient. `METHOD_NOT_ALLOWED` is `.capabilityLost`, and everything else is `.transient(RegistrationErrorCode)`, which keeps the credential and records `lastError` and `lastRefreshFailed`.

A cancelled `PUT` (background expiration) logs `outcome=cancelled`, records nothing, and is reported to the machine as transient so it leaves `.registering`.

### Triggers and coalescing

`RefreshReason` names every trigger: `redeemed`, `tokenChanged`, `preferencesChanged`, `capabilityReturned`, `activation`, `background`, `retry` and `environmentUnknown`. `redeemed` and `capabilityReturned` come from reducer effects. The others go through `requestRefresh(_:origin:)` and `RefreshCoalescer`, which allows at most one registration in flight plus one follow-up:

| Origin | In flight | Queued | Idle |
|---|---|---|---|
| `.activation` (activation, background) | skipped | skipped | enqueue |
| `.demand` (token change, preference change) | becomes the follow-up, latest reason wins | absorbed | enqueue |

A queued job reads the latest values when it sends, so absorbing a request loses nothing. When a `PUT` ends, any follow-up is enqueued exactly once. A `.tokenChanged` job whose token, preferences and last result already match the record finishes without a `PUT`.

- **Activation.** `sceneBecameActive()` requests at most one refresh, choosing the first reason that matches: none while suspended or unpaired; `retry` after a failure or before the first confirmation; `environmentUnknown` when `needsRefresh`; `tokenChanged` when the in-memory token differs from the confirmed one; `activation` when the last success is older than `Timing.pushActivationRefresh` (24 h).
- **Token change.** `didReceiveAPNsToken` keeps the token in memory only, logs its six-character suffix, resumes any `TokenWaiter`, and after start-up requests a `.tokenChanged` refresh when it differs from the confirmed token. `didFailAPNs` records nothing by itself. Only a registration that needed the token records `apnsUnavailable`.
- **Preferences.** `setPreferences` writes the record at once (the operator sees the change immediately) and requests one `.preferencesChanged` refresh. It is ignored while suspended or unchanged.
- **Background.** `BackgroundRefresh.submitNext(lastRefreshAt:)` keeps one app refresh request pending while a pairing exists, with `earliest = max(now, lastRefreshAt + Timing.pushBackgroundRefresh)` (24 h). It cancels the request when there is no pairing. A launch runs `handleBackgroundRefresh`: it loads the store, runs `start()`, requests one `.background` refresh with activation origin and drains the lane. The task completes exactly once (`BackgroundRun`), logged as `push.bg.run outcome=` `skipped`, `refreshed`, `failed` or `expired`. On expiration the running lane job is cancelled. A background run's outcome is never a status. It shows only as `lastBackgroundRunAt` in Diagnostics.

### Capability

`applyCapabilitySample` reads only session-outcome handshakes (`compatible`, `serverTooOld`, `clientTooOld`), because a failed handshake records no capabilities. For the push server, a handshake without `push` suspends registration (`setSuspended(true)`). A newer handshake that lists `push` again resumes it with one `capabilityReturned` `PUT`, at most one per handshake. A push server that disappears from the saved list without a removal in progress ends push locally with no network call (`finishVanished`).

## Delivery and Tap Routing

### Presentation

`NotificationDelegate` is not actor-isolated. In the foreground, `willPresent` always shows the banner, list entry and badge, and plays sound only when the payload carries one. It never interprets the payload, so presentation is the same on any screen and for any server. `CategoryRegistrar` always registers all four `NotificationCategoryID` categories. A `NotificationCategoryContributor` can add actions but never rename or add categories, and a duplicate action identifier logs `push.category.duplicateAction` at fault level.

### Capturing a tap

`didReceive` copies `userInfo`, the delivery date and the action identifier, calls the completion handler at once, interprets the payload with `PayloadInterpreter` (total and never traps; an unusable payload becomes `.undecodable` with destination `.home`), logs `push.payload.decode`, and forwards a `Sendable` `CapturedResponse` with a per-process sequence number. The `UNNotificationResponse` object never leaves the delegate method.

### The readiness hold

A cold-launch tap can arrive before start-up has located the pairing, and attribution needs the epoch log and the push server. `PendingResponseBuffer` holds the latest response for at most `Timing.tapReadinessHold` (1.5 s, below the 2 s cold-launch budget):

- A newer response replaces a held one and restarts the hold. A response with an older sequence number is dropped.
- `markReady()` at the end of start-up releases the held response `.ready`. After that every response is released at once.
- If the hold expires first, the response is released `.holdExpired`, with no attribution.

The coordinator ignores a `.dismiss` action. For `.ready`, it attributes the notification by its delivery date. For `.holdExpired`, it routes with `attribution == nil`.

### Push epochs and attribution

`PushDefaults.epochs` is an append-only log of `PushEpoch { server, since }`, where `server == nil` means push was off. `appendEpoch` is a reducer effect, so every change of push server writes one. `PushEpochLog`:

- keeps the newest 16 entries (`capacity`). An entry dated before the last one (clock moved back) is clamped to the last entry's `since`. A re-pair deliberately appends `{server, now}` after `{nil, now}`.
- `epochInForce(at:in:)` picks the entry with the greatest `since <= at`, latest in the array among equals.
- `attribute(deliveredAt:epochs:current:saved:)` returns `.pushServer` when the epoch in force names the current, saved push server, `.formerServer` when it names another server, and `.pushOff` when push was off then or no epoch covers the date. Trimming the log can only turn an old notification into `.pushOff`, which is the safe answer.

### Planning and executing a tap

`TapPlanner.plan` is pure. It produces only the paths `alert`, `alerts` and `home` and the key `fp`, and a route's server is always a saved id or `nil`.

| Destination | Attribution | Plan |
|---|---|---|
| `alert(fp)` with a valid fingerprint | push server, active and `.live` | Route `alert` with `fp` on the push server |
| `alert(fp)` | push server, not live | Payload sheet "server unreachable" with a handoff; a switch to `home` on the push server first when it is not active |
| `alert`, `invalidAlert` | former server or push off | Payload sheet "no longer connected" |
| `alert`, `invalidAlert` | hold expired | Payload sheet awaiting attribution |
| `invalidAlert` | push server, not live | Payload sheet, no handoff |
| `alerts` | push server | Route `alerts` on the push server |
| `alert(fp)` with no displayable snapshot | push server | Route `alert` with `fp` on the push server |
| `home`, or another case with no displayable snapshot | any | Route `home` (on the push server when attributed) |

`TapRouter` executes a plan in the order dismiss, route, present, and logs `push.tap kind=… attribution=… action=…`. It never touches the network and holds no client.

The payload-only sheet shows what the notification itself said, for the case where live data cannot be shown. Its content is published only while the presentation gate is open (no add flow or onboarding confirmation up); otherwise it is deferred, latest wins. A `PayloadHandoff` watches the store. When the push server becomes reachable (active and `.live`, or `.stale` heard from after the tap), the sheet is dismissed and alert detail opens on that server. If the server is no longer saved, or push ends (`pushEnded()` from clean-up), the sheet is relabelled "no longer connected" and the handoff is dropped. A sheet shown after the hold expired is attributed once start-up finishes (`attributeLate`). Only a still-saved push server changes it, and late attribution never relabels a sheet "no longer connected".

The coordinator presents one sheet at a time. A pairing sheet wins over the payload sheet, because it is operator-initiated and cannot be dismissed mid-redeem.

## Badge

`BadgeController` keeps the app badge equal to the push server's firing count. `BadgeCount.corrected(from:)` reproduces the server's badge rule. It returns `nil` (leave the badge alone) unless Alertmanager's availability is `.known(.current)`. Otherwise it counts alerts whose state is `.known(.firing)` and whose name is not the literal `DeadMansSwitch`, capped at `PushLimits.badgeAlertCap` (1,024). It deliberately matches the heartbeat by literal name, as the server does, rather than with the Alerts screen's rule-aware detection.

Three sources write the badge:

- `session`: the monitoring session's alerts store, whenever its server is the push server and it has a loaded value;
- `oneShot`: at most one separate alerts read per activation, skipped when the session's alerts store already refetches on this foreground return, and cancelled on background;
- `clear`: when push ends, and at start when push is off.

A correction applies only when its read time is strictly later than `lastAppliedBadgeReadAt`, which is persisted in `PushDefaults`. A stored time more than `clockSkewAllowance` (300 s) in the future is treated as absent. Writes are chained, so they land in decision order. Every decision is logged as `push.badge.correct source=… value=… applied=…`.

## Status and Notices

### `NotificationStatus` and `StatusResolver`

The Notifications section shows exactly one `NotificationStatus`. `StatusResolver.resolve(_:)` is a pure function of `StatusInputs`, which the coordinator builds from the pairing record, the permission snapshot, the controller state and the clock. The first match wins:

| Status | When | Problem |
|---|---|---|
| `removedByServer` | No pairing and a removed notice is pending | yes |
| `needsPermission` | Authorisation denied or not determined, or lock screen, Notification Center and banners all disabled | yes |
| `unavailableOnServer` | The record's `capabilitySuspended` flag | yes |
| `registrationFailed` | A storage fault, a last error of `apnsUnavailable` or `storage`, an unconfirmed APNs token whose last `PUT` failed, or never registered with nothing in flight | yes |
| `refreshOverdue(lastSuccess:)` | Registered, and no success for more than `overdueAfter` (14 days) | yes |
| `preferencesPendingSync` | Desired preferences differ from confirmed ones (not during setup) | no |
| `settingUp` | Never registered, registration in flight | no |
| `on` | Otherwise | no |
| `off` | No pairing and no pending removed notice | no |

`isProblem` is an exhaustive switch, so a new case must be classified to compile. While the status is a problem, the Settings tab carries an attention indicator (`settingsIndicator`). `NotificationStatusTable` maps each status to a tone, symbol and text, `.danger` or `.warn` exactly when `isProblem`. A disabled Time Sensitive setting alone is an informational note, never a problem.

`refreshIdentity()` re-evaluates the status after every controller change, updates `DeviceIdentityProvider.identity`, and publishes `.statusChanged` when the status changed.

### No silent failures

Every failure the operator must act on reaches a status, a notice or a result screen:

- A failed registration leaves `lastError` and `lastRefreshFailed` on the record, which feed `registrationFailed` or, over time, `refreshOverdue`. A Keychain write failure sets `storageFault`, which forces `registrationFailed` until a later write succeeds.
- A revoked credential stores a `RemovedNotice` and posts it in the foreground (or at the next activation). It is shown once per process until dismissed, and dismissing it acknowledges it, which leaves `removedByServer`.
- A failed unregister (turn-off, re-pair, move or removal) records a `PushWarning` of kind `oldServerMaySend`. It is persisted in `pendingWarnings`, posted as a banner, re-posted at start-up and listed in Settings until dismissed there.
- Every pairing attempt ends in a `PairingFlowEnd`, and every non-silent end shows a result with a cause and a next step.

The deliberate exceptions are best-effort clean-up that cannot change what the operator sees (leftover `DELETE`s, background-task outcomes, a failed background submit, a failed badge write). These are logged and, where useful, shown in Diagnostics, but never become a status.

## Persistence and Secrets

### What is stored where

| Store | Contents | Lifetime |
|---|---|---|
| Keychain attachment `push/credential` (per server) | The `DeviceCredential`, UTF-8 | Until push ends for the server |
| Keychain attachment `push/pairing` (per server) | `PairingRecord` JSON: device id, display name, environment, desired and confirmed preferences, confirmed APNs token hex, refresh times, last error, `capabilitySuspended`, `needsRefresh` | Until push ends for the server |
| `UserDefaults` key `pulse.notifications.v1` | `PushDefaults` JSON: `epochs`, `pendingWarnings`, `pendingRemovedNotice`, `lastBackgroundRunAt`, `lastAppliedBadgeReadAt` | Survives updates, not a reinstall |
| Memory only | The APNs token, the pairing token, the status, notices on screen | The process |

Keychain items go through ConnectionStore's `ServerAttachmentStore`, with accessibility `AfterFirstUnlockThisDeviceOnly` and never synchronised. Attachments are keyed by server, so a server's push data is deleted with it. `PushDefaults` holds nothing secret. `PushDefaultsStore` keeps the decoded value in memory and writes every change through. Corrupt JSON reads as empty and logs `defaults.decode`.

### Credential confinement

- `DeviceCredential` is not printable, not reflectable, not `Codable` and not `Equatable`. Its `description` is `"<redacted>"`. The raw value is read only through `revealForAuthorization()`, and within the Notifications sources only `PairingStore` calls it.
- The credential is read from the Keychain on every use and never cached. `DeviceIdentityProvider.credential(for:)` returns it only for the current push server.
- The pairing token exists as a `String` only inside `PairingTokenBox`, from the link until `take()` (by the controller at lane entry) or `discard()` (every other exit). The box is not printable, reflectable, `Codable` or `Equatable`.
- The APNs token lives in memory only. The record stores the confirmed hex, which is never logged. Logs carry only its last six characters.
- `NotificationDiagnosticsSnapshot` has no field that could hold a credential, pairing token or APNs token.

`NotificationsSecretScanTests` enforces these rules over the source: no log statement interpolates a credential, token, secret or display name; the reveal functions are called only in their one file; views never touch a credential or an APNs token and render payload text only through `Text(verbatim:)`; and a host is logged only with private privacy.

Publishing follows deletion. The reducer orders `deleteAttachments` before `publish`, so a feature that observes `DeviceIdentityProvider.changes()` stops using a credential only after it is already gone. In Debug builds, the `.publish` effect asserts that the ending server's credential no longer exists.

## Server Removal

`PushRemovalParticipant.prepareForRemoval(of:)` calls `PushController.prepareRemoval(of:)`. ConnectionStore awaits its participants for at most `Timing.removalCleanup` (5 s). Removal deliberately runs outside the lane, so it never waits behind a `PUT`:

1. If the server is not the push server, nothing happens.
2. The server is added to `removing` and the generation is bumped. Any running job stops at its next check without writing, and jobs that enter later drop with `.serverRemoved`.
3. The nickname is remembered for a warning recorded after the entry is gone.
4. A `DELETE` with the credential is raced against `removalCleanup` minus 1 s, so it finishes inside the store's window. A timeout counts as a failed unregister.
5. `.removalPrepared(key, unregisterSucceeded:)` runs the release tail, publishes `.serverRemoved`, and records an `oldServerMaySend` warning when the `DELETE` failed.

If the server being removed is the target of a move whose old server has not been released yet, the reducer drops the move and keeps the old server as the registered push server. The redeem job sees the new generation and stops.

The participant touches only attachments, `UserDefaults`, the notification center and the notice center, never a store or registry mutation. Attachments that fail to delete are kept in `undeleted` and retried at each activation.

## Logging

All lines use `Logger.pulse(.notifications)` with stable `push.<area>.<event>` names and `key=value` fields. Server ids (UUIDs), enum case names and token suffixes are public. No host, credential, pairing token, full APNs token or display name is ever interpolated.

| Line | Level | Fields |
|---|---|---|
| `push.pair.claimed` | info | `server` |
| `push.pair.outcome` | info / error | `server`, `mode` (`fresh`, `repair`, `move`, `none`), `outcome` |
| `push.permission` | info | `authorization`, `requested` |
| `push.apns.token` | info | `tokenSuffix`, `changed` |
| `push.apns.failed` | error | `domain`, `code` |
| `push.register.outcome` | info for `ok`, else error | `server`, `reason`, `outcome` (`ok`, `revoked`, `capabilityLost`, `transient.<code>`, `cancelled`), `tokenSuffix` |
| `push.unregister.outcome` | info for `ok` / `noCredential`, else error | `server`, `cause` (`turnOff`, `repair`, `move`, `removal`, `reconcile`), `outcome` |
| `push.revoked` | error | `server` |
| `push.capability` | info | `server`, `hasPush` |
| `push.generation.drop` | info | `op` |
| `push.store.fault` | fault | `op`, `status` (the `OSStatus`, or 0) |
| `push.locate.duplicate` | fault | `count` |
| `push.bg.submit` | info / error | `outcome` (`submitted`, `failed`, `registerFailed`) |
| `push.bg.run` | info | `outcome` (`skipped`, `refreshed`, `failed`, `expired`) |
| `push.payload.decode` | info | `kind`, `outcome` (`ok`, `fallback`, `undecodable`) |
| `push.tap` | info | `kind`, `attribution` (`pushServer`, `formerServer`, `pushOff`, `unattributed`), `action` |
| `push.badge.correct` | debug / error | `source` (`session`, `oneShot`, `clear`), `value`, `applied` |
| `push.category.duplicateAction` | fault | `category` |
| `push.entry.refill` | fault | none |

`push.store.fault` `op` values are `locate.timeout`, `locate.read`, `locate.orphan`, `reconcile.leftover`, `pairing.read`, `pairing.write`, `pairing.decode`, `credential.read`, `attachments.delete`, `defaults.decode`, `defaults.encode` and `identity.deviceID`.

## Design Rationale

- **A pure reducer behind a serial lane.** Pairing, refresh, turn-off, capability changes and revocation all touch the same two Keychain items and the same server registration. Running every change through one FIFO lane removes interleavings, and keeping the decisions in `RegistrationMachine` lets property and sequence tests cover every event order without a device, a Keychain or a network.
- **Generation fencing rather than cancellation.** A job that has sent a request cannot un-send it, and cancelling mid-write could leave a credential without its record. Fencing by generation lets removal end push at once while a running job finishes its I/O and then stops without writing. A redemption that completes after the fence hands its new credential back.
- **Removal outside the lane.** A removal must finish inside the store's bounded window. Queued behind a slow `PUT`, it could miss that window and leave the server registered.
- **Release before acquire.** Re-pair and move unregister the old pairing before redeeming the new one, so the phone is never registered with two servers and never receives pushes it can't attribute. A failed redemption leaving push off is the accepted cost, and the result says which server was released.
- **Coalesced refresh.** Activation, token and preference changes can arrive together. One `PUT` in flight plus one follow-up that reads the latest values at send time gives the same final server state with the fewest requests. Activation-origin requests are dropped while anything is pending, so foregrounding repeatedly never queues work.
- **An epoch log for attribution.** A notification's payload carries no server identity. The log records which server was the push server at each moment, so a tap after a move or turn-off is attributed by its delivery date and never routed to the wrong server.
- **A bounded readiness hold.** Waiting for start-up gives a cold-launch tap its attribution in the common case, and the 1.5 s bound keeps the tap responsive when the Keychain or the saved list is slow. Late attribution then upgrades the sheet when it can.
- **A payload-only sheet instead of a stale route.** When the push server is unreachable or no longer the push server, opening alert detail would show unrelated or missing data. The sheet shows what the notification said, and the handoff opens the live alert as soon as the server is reachable.
- **Codes, not statuses.** Mapping refusals by contract code means a proxy that rewrites an HTTP status can't cause a credential deletion. Only an enveloped `UNAUTHORIZED` revokes.
- **One status, strict precedence, no silent failures.** An operator relying on push for alerting must know when it is not working. A single status with a fixed precedence, an attention indicator and persisted notices means every failure the operator can act on is visible, while best-effort housekeeping stays in logs and Diagnostics.
- **Secrets confined by type and by test.** Redacted types make an accidental print harmless, and the source scan fails the build when a log line or view reaches a secret. Keychain items stay on this device, and nothing secret reaches `UserDefaults`.
