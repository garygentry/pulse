# iOS Monitoring

iOS Monitoring adds the read-only monitoring screens to the Pulse iPhone app: **Overview**, **Alerts**, **Estate** and **Timeline**, plus alert detail and target detail. They show roughly what the web UI's views of the same names show, laid out for a phone. They stay current while the app is in the foreground and never present missing, stale or truncated data as a healthy estate. The feature also provides two things later iOS features build on. One is the `pulse://open/…` **detail routes** that notification and widget taps land on. The other is a SwiftUI-free **logic module**, `MonitoringCore`, that computes estate health and alert summaries straight from contract data.

The phone never changes anything. Acknowledgements, silences and estate findings are shown but can't be edited.

The feature lives in two Swift package targets inside `apps/ios`. Both are private to the app; neither is published.

| Target | Package | What it holds |
|---|---|---|
| `MonitoringCore` | `apps/ios/Packages/PulseKit` | Pure derivation over PulseKit wire models: grouping, sorting, facets, routing explanation, lane building, chart specs, route grammar. Imports only `Foundation` and `PulseKit`; builds and tests on macOS. |
| `Monitoring` | `apps/ios/Packages/PulseApp` | SwiftUI screens and runtime: `MonitoringModule`, `MonitoringCoordinator`, `MonitoringSession`, `ViewStore`, `HistoryLoader`, the route handlers, view preferences and accessibility support. |

## Quick Start

Run the mock server and point a Debug build of the app at it:

```bash
# Terminal 1: serve the committed contract fixtures on 127.0.0.1:8787
swift run --package-path apps/ios/Packages/PulseKit pulse-mock --port 8787

# Terminal 2: launch the installed Debug app in a booted simulator against the mock
xcrun simctl launch booted com.example.pulse -PulseDebugMockServer http://127.0.0.1:8787
```

The app lands on Overview. Type a condition name into the mock's terminal (`silent`, `unreachable`, `notReady`, …) to see the stale and unreachable presentations, or `tick` to publish a live update. To serve a different fixture for one operation, pass `--scenario OP=NAME`, for example `--scenario alerts=max-size` to fill the Firing list to its contract cap.

To open a screen by link, with the app running:

```bash
xcrun simctl openurl booted 'pulse://open/alerts?tab=firing&sev=critical,warning'
xcrun simctl openurl booted 'pulse://open/timeline?range=6h&sel=host:web01'
```

Verify everything (MonitoringCore on the host, the Monitoring and UI tests on a simulator):

```bash
bun run verify:ios                                         # apps/ios/scripts/verify, stages 1–6
swift test --package-path apps/ios/Packages/PulseKit       # MonitoringCoreTests only, fast
```

Compute estate health from a snapshot without any screen (what `ios-glance` does):

```swift
import MonitoringCore
import PulseKit

func badgeText(for snapshot: OverviewSnapshotV2) -> String {
  let health = OverviewSummary.health(snapshot)
  let firing = health.alertsPart.isCurrent ? "\(health.firingCount) firing" : "alerts unavailable"
  return "\(health.worst.rawValue) · \(firing)"
}
```

## Key Concepts

### One session per active server

`MonitoringCoordinator` owns at most one `MonitoringSession`, for the active server. A session holds everything monitoring knows about that server: four view stores (overview, alerts, estate, timeline), the Alerts tab and filters, the Estate tab, search and findings filter, the Timeline range and pause state, history loaders, and the last-seen memory used by detail screens. When the active server changes, the coordinator cancels the old session and builds a new one. Nothing from the previous server can appear, and filters reset. Only the Overview grouping and sort, which apply to every server, and each server's collapsed groups are stored on disk.

### Views refetch by identity, history by timer

Each `ViewStore` fetches once on first display and then follows the connection store's `identityChanged(view)` stream. It refetches only when the server says the view's identity changed, so an unchanged view is never downloaded again. History charts are not signalled by the stream. A `HistoryLoader` refreshes every 60 seconds while its chart is on screen, the app is foregrounded and the connection is live. On the Timeline it also stops while the window is paused.

### Part state is separate from connection state

The connection state (live, stale, unreachable, incompatible, …) belongs to the foundation chrome. Inside a payload, each source or section carries its own availability, which `MonitoringCore` turns into a `PartState`: `.current`, `.stale`, `.unavailable` or `.notConfigured`. Anything that isn't `.current` renders with a marker and is never shown as empty or healthy. `ContentState.decide` is the single rule every list uses to choose between loading, empty, filtered-empty and content. It never produces "nothing here" for non-current data.

### "May be incomplete"

The contract caps many lists (1,024 alerts, 100 hosts, 4,096 signals, …). `ContractLimits` mirrors every cap a screen renders. A list whose count reaches its cap shows "May be incomplete — showing N", because a trimmed list can't be told apart from one that is exactly full.

### Parity with the web, pinned by generated files

Where the web and the app show the same fact, they agree on wording, ordering and status semantics. `MonitoringCore` is a port of the web's pure monitoring models. It is tested against `web-monitoring-parity.json`, and the screens' copy against `web-monitoring-copy.json`. Both are generated from the web modules by `bun run ios:monitoring-parity`. Four differences are deliberate:

| Behaviour | Web | iOS |
|---|---|---|
| Heartbeat (dead-man) alert | Hidden from the Firing list | Shown in server order |
| Tapping a swimlane interval | Always opens the filtered Firing list | Opens alert detail when exactly one current alert matches, else the filtered Firing list |
| Routing mismatch | Expected and actual receivers shown side by side | Mismatch computed from the estate's `routingOverrides` against `alert.receivers` |
| List at its contract cap | No marker | "May be incomplete — showing N" |

### Status is a tone, never a colour

`MonitoringCore` returns `TargetStatus`, `SeverityKey` and `PartState` values, never colours. Screens map them through the foundation's `StatusTables` (in `AppShell`), which always produces colour, icon and text together.

## Package Exports

| Product / import | Description |
|---|---|
| `MonitoringCore` (`PulseKit` package) | Logic: `OverviewSummary`, `OverviewGrid`, `FiringList`, `AlertFacets`, `RoutingExplanation`, `AlertDetailModel`, `TargetDetailModel`, `InventoryTree`, `CoverageModel`, `FindingsModel`, `LaneTree`, `LaneEvidence`, `SeverityRows`, `ChartSpecs`, `HistoryFailure`, `MonitoringRouteGrammar`, `EstateClock`, `PartState`, `ContentState`, `ContractLimits`, … |
| `Monitoring` (`PulseApp` package) | Screens and runtime: `MonitoringModule`, `MonitoringCoordinator`, `MonitoringSession`, `ViewStore`, `HistoryLoader`, `DetailMemory`, `ViewPreferences`, `OverviewRoot`, `AlertsRoot`, `EstateRoot`, `TimelineRoot`, `AlertDetailView`, `TargetDetailView`, `HistoryChart`, `MonitoringDestination`, `MonitoringRoutes`, `MonitoringRouteInbox`, `RouteIntent`, `MonitoringTiming` |

Import rules are enforced by tests. `MonitoringCore` may import only `Foundation` and `PulseKit` (`MonitoringCoreImportTests`). `Monitoring` may not import `UIKit`, `Onboarding`, `Settings`, `Diagnostics`, `DebugSupport` or `PulseMock`, and no foundation module may import either monitoring target (`ImportRulesTests`).

## Deep Links

| Path | Parameters | Opens |
|---|---|---|
| `alert` | `fp`: 16 lowercase hex characters (required) | Alert detail over Alerts |
| `target` | `kind`: `host` or `service`; `id`: drilldown id, 1–512 bytes (both required) | Target detail over Estate |
| `alerts` | `tab`: `firing` (default), `catalog`, `silences`; `sev`, `state`, `group`, `hs`, `family`, `ack` (`acked`/`unacked`): comma lists; `target`: drilldown id alias for `hs` | The Alerts tab with exactly these filters |
| `estate` | `tab`: `inventory` (default), `coverage`, `findings` | The Estate tab |
| `timeline` | `range`: `1h`, `6h`, `24h` (default), `7d`; `sel`: lane ref such as `host:web01` | The Timeline, live, with that lane highlighted |

Add `server=<server-id>` to target a saved server. A list link replaces that tab's filters, so a link with no filters clears them. An alert or target that no longer exists opens its "no longer active" or "not in the current estate" state rather than failing.

## Configuration

Monitoring has no configuration file. Its fixed timings live in `MonitoringTiming`:

| Constant | Value | Meaning |
|---|---|---|
| `historyRefresh` | 60 s | History chart refresh period while visible, foregrounded and live |
| `routeIntentHold` | 10 s | How long a list-route intent for another server waits for that server's session |
| `overloadedRetryFloor` | 1 s | Minimum wait before retrying a `HISTORY_OVERLOADED` history read |
| `selectionHighlight` | 2 s | How long a route-selected Timeline lane stays outlined |
| `timelineNowTick` | 60 s | How often the live Timeline window's end advances |

Stored preferences (`UserDefaults.standard`, declared in `PrivacyInfo.xcprivacy` under reason `CA92.1`):

| Key | Value | Default |
|---|---|---|
| `monitoring.overview.v1` | JSON `{formatVersion: 1, groupBy, sortBy}` | group by class, sort by status |
| `monitoring.overview.collapsed.v1.<server-uuid>` | JSON array of collapsed group ids (≤ 256 ids, ≤ 512 code units each) | none |

Debug builds accept `-PulseDebugTimelinePausedOffset <seconds>`, which starts each new session's Timeline paused that far in the past.

## When to Use

- Use `MonitoringCore` to compute anything the screens show (estate health, firing counts, grouping, facet matching, routing explanation) from contract payloads, for example in a widget or Live Activity.
- Use `MonitoringRouteGrammar.url(for:server:)` or `pushRoute(screen:fingerprint:)` to build a link into a monitoring screen. Don't build `pulse://open/…` strings by hand.
- Host a section root or detail view in another surface by injecting `MonitoringCoordinator`, `ConnectionStore` and `Router` into the environment.

## When Not to Use

- Don't fetch monitoring data yourself from screen code. Go through the session's `ViewStore`s and `HistoryLoader`s, which carry the server, reader and staleness guards.
- Don't map a `TargetStatus` or `SeverityKey` to a colour in Monitoring. Use `StatusTables` in `AppShell`.
- Don't use it for writes. Acknowledging, silencing and estate edits are out of scope.
- Don't use it for non-active servers, cross-server views or offline caching. A session exists only for the active server, in memory.

## Further Reading

- [Architecture](./architecture.md): module split, session lifecycle, fetch discipline, routes and partial-data handling
- [API Reference](./api-reference.md): public types and functions in `MonitoringCore` and `Monitoring`
- [Integration Guide](./guides/integration.md): hosting screens, opening routes, extending a screen and testing
- [iOS app README](../../../apps/ios/README.md): mock server, verify script, Performance plan and parity regeneration
