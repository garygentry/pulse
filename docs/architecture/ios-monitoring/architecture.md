# Architecture

This document covers how iOS Monitoring is put together: how the code is split across modules, how a session follows the active server, how data is fetched and applied, how links reach screens, and how partial data and web parity are handled.

## System Overview

```mermaid
graph LR
  App[Pulse app target] --> Mon[Monitoring]
  Mon --> Shell[AppShell]
  Mon --> Core[MonitoringCore]
  Mon --> Charts[Swift Charts]
  Shell --> CS[ConnectionStore]
  CS --> PK[PulseKit]
  Core --> PK
  Diag[Diagnostics] --> CS
```

| Layer | Responsibility |
|---|---|
| `PulseKit` (foundation) | Wire models, `PulseClient`, live event stream |
| `ConnectionStore` (foundation) | Active server, connection state, `identityChanged(view)` streams, `ReadFailureLog` |
| `AppShell` (foundation) | Tabs (`SectionRegistry`), `Router` and `RouteRegistry`, `StatusTables`, chrome, `StateView` |
| `MonitoringCore` | Pure, synchronous derivation from wire values to display models. No SwiftUI, no I/O, no logging |
| `Monitoring` | Sessions, fetching, screens, routes, preferences, accessibility |

`MonitoringCore` sits in the `PulseKit` package so it builds for macOS and runs under `swift test` on the host, next to `PulseKitTests`. Everything the screens decide (ordering, filtering, effective status, routing explanation, lane segments, chart selection) is a static function or value type here, which is what lets `ios-glance` reuse it without the app.

`Diagnostics` reads the `ReadFailureLog` that Monitoring writes into, through `ConnectionStore`. It never imports Monitoring.

## Composition

`AppComposition` calls `MonitoringModule.install(store:sections:routes:router:)` once at launch. `install` performs no I/O and starts no task. It:

1. creates the `MonitoringCoordinator` for `store`;
2. registers the four section roots in `SectionRegistry`, each wrapped in a `MonitoringHost`. Alerts registers a badge closure that reads `coordinator.session?.badgeCount`;
3. registers the five route paths (`alert`, `target`, `alerts`, `estate`, `timeline`) in `RouteRegistry` through `MonitoringRoutes.register(in:)`;
4. registers `PreferencesRemovalParticipant` with the store, so removing a server deletes its collapsed-group key.

The app stores the coordinator in `AppEnvironment.monitoring`, injects it with `.environment(env.monitoring)`, and forwards scene-phase changes to `sceneBecameActive()` and `sceneEnteredBackground()` after the store's own handlers.

## Session Lifecycle

```mermaid
sequenceDiagram
  participant Host as MonitoringHost (.task id: active server)
  participant Coord as MonitoringCoordinator
  participant Old as old MonitoringSession
  participant New as new MonitoringSession
  participant Inbox as MonitoringRouteInbox
  Host->>Coord: activeServerChanged()
  alt same server
    Coord-->>Host: no-op
  else different server
    Coord->>Old: cancel()  (stores and loaders discarded)
    Coord->>New: init(server:) + overview.ensureStarted()
    Coord->>New: visibleSection = carried section
    Coord->>Inbox: noteSessionBuilt(server:)
  end
```

- **The coordinator owns the session, not a view.** Each section root is wrapped in `MonitoringHost`, whose `.task(id: store.active?.id)` asks the coordinator to follow the active server. Repeated calls for the same server do nothing, so four hosts racing on launch build one session.
- **A switch is a clean break.** `cancel()` marks the session discarded. Every store and loader stops issuing and stops applying, and the session is dropped. The new session's subtree gets `.id(session.server.id)`, so every `@State` in the screens (sheets, expansion, announcer baselines) starts fresh. Only the visible section carries over.
- **Overview starts immediately.** A new session calls `overview.ensureStarted()` in its initialiser, because the landing section, the Alerts badge and the estate clock all depend on it. The other stores start on first display.
- **Background suspends; foreground resumes.** `ForegroundObserver` ignores the first `.active` after launch. On background it suspends every store (follow task and in-flight fetches cancelled, values kept) and every loader. On foreground it resumes every started store, refetches the stores the visible screen needs (`visibleStores`), and restarts the visible loaders.

`visibleStores` is what the screen on view needs: Overview → overview; Alerts → alerts; Estate → estate; Timeline → overview and timeline; alert detail → alerts, estate and overview; target detail → overview, estate and timeline. Pull to refresh (`refreshVisible`) uses the same set.

## Fetch and Apply Discipline

### `ViewStore`

One `ViewStore<Value>` per current view (`OverviewSnapshotV2`, `AlertsPayload`, `EstatePayload`, `TimelinePayload`).

```mermaid
stateDiagram-v2
  [*] --> idle
  idle --> loading: ensureStarted() / refresh()
  loading --> loaded: value applied
  loaded --> loaded: newer value applied
  note right of loaded: failures keep value and phase,\nset lastFailure
```

- **Issue guard.** A fetch is issued only when the store is neither discarded nor suspended, its server is still active, the connection isn't `incompatible`, and the current reader's `baseURL` equals the session server's. The reader is resolved from `store.client` on every fetch and never cached, because `ConnectionStore.client` isn't observable.
- **Apply guard (three-way check).** A result applies only if (1) its token is newer than the last applied one (`RequestSequencer`), (2) the session's server is still active, and (3) the reader that answered is still the current reader, compared by `ObjectIdentifier`. A late response from a previous server or a replaced client is dropped.
- **Unstructured tasks.** Fetches run in tasks the store owns. Cancelling a view's `.task` never cancels a request. Only `suspend()` and `cancel()` do.
- **Follow loop.** `identityChanged(view)` is subscribed synchronously, so no yield is lost between subscribe and iterate. A yield that arrives while a follow fetch is in flight is remembered and run once afterwards, never concurrently.
- **Failures.** A failure other than `.cancelled` keeps the last value and phase and sets `lastFailure`. It is reported three ways: to the connection store (`reportReadFailure`, which may change the connection state), to the `ReadFailureLog` (shown in Diagnostics), and to the `monitoring` log category, by case name only.
- **Unchanged values don't publish.** `value` is assigned only when the new value differs, so an identical refetch doesn't invalidate views.

`ViewValueGate` turns a store into the three screen states: content once a value exists, `StateView.error` if the *first* fetch failed terminally (anything but `.notReady` and `.cancelled`), and `StateView.loading` otherwise.

### `HistoryLoader`

One loader per chart per scope, cached on the session by `"<scope>|<spec.id>"`. A `.detail` loader keeps its own range. A `.timeline` loader follows `session.timelineRange` and the pause state.

- **Visibility-counted.** `appear()`/`disappear()` are balanced, because two screens can share a loader. When the last screen leaves, the in-flight request, the timer and any overloaded wait are cancelled.
- **Latest request only.** The apply check adds two conditions to the view store's: the token must be the *latest issued*, and the requested range must equal the current effective range.
- **Refresh conditions.** The 60-second timer fetches only while visible, foregrounded, connection `.live`, not paused (timeline scope), not omitted, not in a non-retryable failure, and not waiting out an overload.
- **Failures are confined to the chart.** `HistoryFailure.classify` maps the error. History failures are recorded in the read-failure log and logged, but never reported to the connection state.

| Failure | Behaviour |
|---|---|
| `overloaded(retryAfter:)` | Automatic retry after `max(Retry-After ?? 1 s, 1 s)`; Retry hidden meanwhile |
| `modelChanged` | One automatic refetch; the message shows only if it repeats |
| `rangeUnsupported(suggested:)` | Offers the largest offered range shorter than the current one |
| `omitted` (`QUERY_NOT_FOUND`) | The chart is removed; the timer stops |
| `targetNotFound`, `notApplicable` | Message, no Retry |
| everything else | Message with Retry |

## Navigation and Routes

### Destinations

`MonitoringDestination` (`.alert(fingerprint:)`, `.target(TargetKey)`) is the only value Monitoring pushes onto a navigation path. `MonitoringHost` installs `.monitoringDestinations()` once per section, outside its session check, so alert and target detail can be pushed from any section at any time, also in the same step as a server switch. The pushed detail follows the active server itself, because a covered section root does not run its task.

### Detail routes and list routes

```mermaid
graph TD
  URL["pulse://open/&lt;path&gt;?…"] --> Router[AppShell Router]
  Router --> H[MonitoringRoutes.routeHandler]
  H --> G[MonitoringRouteGrammar.parse]
  G -->|failure| E[".invalidParameters(name)"]
  G -->|alert / target| D["RouteDestination(section, path: [MonitoringDestination])"]
  D --> S1[inbox.supersede]
  G -->|alerts / estate / timeline| L["RouteDestination(section)"]
  L --> P["inbox.post(RouteIntent, server:)"]
  P --> R[Section root: RouteIntentReceiver takes and applies]
```

- **Detail routes** (`alert`, `target`) resolve to a destination path the router pushes directly: alert detail over Alerts, target detail over Estate. They also clear the inbox, so an older list link can't apply after a newer detail link.
- **List routes** (`alerts`, `estate`, `timeline`) carry state the router can't reach: tab, filters, range, selection. The handler posts a `RouteIntent` to `MonitoringRouteInbox.shared`. The section root's `RouteIntentReceiver` takes the intent for its section and the session's server, then applies it to the session (`RouteIntentApplication`).
- **Cross-server links.** A list link for another server waits in the inbox while the router asks the operator to confirm the switch. It survives only the *next* `noteSessionBuilt(server:)`, only if that session is for the link's server, and only within `routeIntentHold` (10 s). Any newer post or supersede clears it.
- **The handler is a nonisolated static function**, not a closure or `@MainActor` method. Both alternatives miscompile with typed throws. It resolves synchronously and enqueues the inbox effect on the main actor, so effects apply in handler order.
- **Rejections** log `monitoring.route.rejected path=… param=…` with the parameter *name* only, never its value.

The grammar is pure and total. `parse(encode(r)) == .success(r)` holds for every route the module can produce. Every parameter is bounded: fingerprint exactly 16 lowercase hex characters; ids ≤ 512 UTF-8 bytes with no control characters; ≤ 64 values per facet, each ≤ 1,024 bytes, ≤ 4,096 bytes per facet parameter; built URLs ≤ 2,048 bytes. The `target=<id>` alias expands to `hs ∈ {id, endpoint:id}` and is narrowed to whichever value exists once an alerts payload is available. Legacy double-prefixed refs (`host:host:x`, `service:svc:x`) are normalised.

In-app jumps (for example "Show firing alerts for this target") go through `MonitoringJump.open`. It encodes the route and calls `router.open(… origin: .inApp(operatorInitiated: true))`, but only if the session still belongs to the active server.

## Derivation in MonitoringCore

Screens hold no business rules. Each one derives its display model from current values through `MonitoringCore`, memoised in the view (`DerivationMemo`, `HeldDerivation`) so a render recomputes only when inputs change.

| Screen | Derivation |
|---|---|
| Overview | `OverviewSummary.stats` (stat cards), `FiringStrip.decide` (firing strip with stale/last-good notice), `OverviewGrid.groups` (group by class/status/name, sort worst-first) |
| Alerts · Firing | `FiringList.visibleRows` + `AlertFacets` (OR within a facet, AND across facets), `AlertsSourceSummary` headline |
| Alerts · Catalog / Silences | `AlertRows.ruleRows`, `RuleFamilyIndex`, `SilenceResolution` |
| Alert detail | `AlertDetailModel.build`: presence, related alerts on the same target, silences, `RoutingExplanation`, history key |
| Estate · Inventory | `InventoryTree.model` + `EstateSearch`, `Relationships.rows` |
| Estate · Coverage / Findings | `CoverageModel.make`, `FindingsModel.make` |
| Target detail | `TargetDetailModel.build`: presence, effective status, signals, checks, alerts, charts, links, parent/children; `DeclaredFacts`, `ScrapeHealth` |
| Timeline | `LaneTree.build` → `ProblemOrder`/`HostOrderMemo` (problem hosts first, order stable while the window is unchanged) → `LaneEvidence.segments` per lane → `SeverityRows.build` for the alert swimlane → `IntervalNavigation.target` on tap |
| Charts | `ChartSpecs.forTarget` / `alertHistory`, `HistoryRanges.offered`, `ChartSeries.make`, `ChartSummary.make`, `AlertLaneMatching` |

### Effective status

There are two rules, each pinned under its own parity key:

- **Overview rule** (`EffectiveStatus.of`): suppressed stays suppressed; non-current availability or an unknown status becomes `.unknown`; anything else is kept. Used by Overview cells, target detail and Timeline lanes.
- **Estate rule** (`EffectiveStatus.estate`): stale *and* `.ok` becomes `.unknown`. Used by Inventory, Coverage and declared-versus-scraped.

An empty estate's worst status is `.unknown`, never `.ok`.

### Detail subjects that disappear

`DetailMemory` remembers every alert and target seen in applied values for the session, bounded to the contract caps with oldest-first eviction. When the subject is missing from current data, alert detail shows **no longer active** and target detail shows **not in the current estate**, built from the remembered facts. A link to a subject never seen in the session gets the same state with nothing remembered.

## Degradation and Partial Data

| Signal | Source | Presentation |
|---|---|---|
| Connection state | `ConnectionStore.state` | Foundation chrome and banner, over whatever content applies. Last values stay visible with their age |
| `PartState` | Per-source or per-section availability in the payload | `PartMarker` with the last good time; never rendered as empty or healthy |
| `ContentState` | `ContentState.decide` | Loading, empty (with a specific `EmptyReason`), filtered-empty (offers to clear filters) or content |
| Contract cap reached | `ListCompleteness.mayBeIncomplete` | `IncompleteMarker`: "May be incomplete — showing N" |
| Estate time zone fell back | `EstateClock.showsFallbackMarker` | "TZ not configured — showing UTC". Before any overview arrives, `EstateClock.utc` already carries the marker |
| History failure | `HistoryLoader.phase` | `ChartFailureView` inside the chart only |

Some lists are deliberately left unmarked. `recentChecks` is trimmed fair-share per endpoint, so reaching its cap doesn't make any one endpoint's list incomplete. Target detail marks only the per-target checks list. The estate model's own collections have no count cap.

## Web Parity

`MonitoringCore` reproduces the web's pure models, so the two clients can't drift silently:

- `scripts/ios/monitoring-parity.ts` imports the web's own functions in place (`createEstateClock`, `formatChartValue`, `buildLanes`, `isAlertOwnLane`, status tables, `CONTRACT_LIMITS`, …). It runs them over the contract fixtures and writes the outputs to `web-monitoring-parity.json` (logic) and `web-monitoring-copy.json` (copy, VoiceOver labels, preference limits). The generator is deterministic: no clock, randomness, environment or locale.
- `WebParityTests` (MonitoringCoreTests) and `CopyParityTests` (MonitoringTests) assert against those files, and `tests/ios/monitoring-parity.test.ts` fails `bun test` when either file is stale.
- Status indirections that `MonitoringCore` can't import from `AppShell` (`COVERAGE_STATUS`, `DIFF_STATUS`, `SWIM_ROW_STATUS`) are copied into `CoreIndirections`, and `CoverageTableParityTests` checks them key by key against `StatusTables`.

The four deliberate differences (heartbeat shown, unique-match interval tap, computed routing mismatch, "may be incomplete") are asserted as differences, not equality.

## Accessibility

- `LiveAnnouncer` posts polite VoiceOver announcements on the screen on view for two changes only: the firing count ("2 new firing alerts") and the worst status shown. The text holds counts and status labels, never alert or target names. The first observation sets the baseline.
- Timeline lanes expose a summary (`LaneSummary`, `LaneAccessibility`). Charts provide an `AXChartDescriptor` (`ChartDescriptor`) for audio graphs.
- Accessibility audits and screenshots (light/dark, default and AX5 text sizes) run in `PulseUITests`.

## Performance Characteristics

- Derivations are linear or `n log n` in the list size, and memoised per input in the views. `TimingBudgetTests` holds the core derivations to a budget at contract-cap sizes.
- Lane evidence is cached per lane (`LaneEvidenceCache`), so a live tick recomputes only lanes whose inputs changed.
- The `Performance` test plan (`MonitoringScrollPerformanceTests`) measures the scroll hitch ratio of every monitoring list at its contract cap, against the `max-size` mock scenarios. It is a manual on-device release step with a 5 ms/s threshold. It is skipped by the Verify plan and never gated in CI.

## Security and Privacy Boundaries

- Read-only: no write endpoint is called.
- Route parameters are untrusted. The grammar bounds every value, never traps, and reports only parameter names.
- Logs (`LogCategory.monitoring`) carry view kinds, stable screen ids, query ids and error case names. They never carry drilldown ids, endpoints, alert names or other estate data. `ChartSpec.id` contains a drilldown id and is never logged. `failureKey` is the loggable form.
- Monitoring data lives only in memory and dies with the session. Only the two preference keys reach disk.

## Design Rationale

- **Logic in a SwiftUI-free module.** Widgets and Live Activities need the same summaries without the app's screens. Keeping the module free of UI imports also lets it be tested against the web on macOS in seconds.
- **Coordinator-owned sessions.** Tying a session to a view `.task` would cancel and rebuild it on every tab switch, and four hosts would race to build their own. One owner, idempotent on the same server, makes a server switch the only reset.
- **Refetch by identity rather than polling.** The contract's live stream already says which view changed. Polling views would download unchanged payloads and drain battery. History has no stream signal, so it alone uses a visible-only timer.
- **An inbox for list routes.** Route handlers run in the router and can't reach the session, and a cross-server link must outlive a confirmation dialog and a session rebuild. A small, time-bounded, latest-wins inbox gives that without persisting link parameters.
- **Departing from the web in four places.** Each difference makes the phone more explicit about data the operator can't otherwise inspect: the heartbeat is visible, a tap lands on the one alert it means, routing gaps are computed, and truncation is marked.
