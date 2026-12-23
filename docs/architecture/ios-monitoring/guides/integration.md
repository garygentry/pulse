# Integration Guide

This guide covers using iOS Monitoring from other iOS features and extending it inside the app. Monitoring is already installed by `AppComposition`, so most work either *consumes* its two contracts, the `monitoring-views` logic and screens and the `detail-routes` links, or adds behaviour inside `Packages/PulseKit/Sources/MonitoringCore/` and `Packages/PulseApp/Sources/Monitoring/`.

## Run It Locally

```bash
# Mock server with the committed contract fixtures
swift run --package-path apps/ios/Packages/PulseKit pulse-mock --port 8787

# Fill one view to its contract cap, or serve a particular history fixture
swift run --package-path apps/ios/Packages/PulseKit pulse-mock --scenario alerts=max-size --scenario history-alerts=max-size-intervals
```

Point the Debug app at it with the `-PulseDebugMockServer http://127.0.0.1:8787` launch argument, either ticked in the scheme or passed to `xcrun simctl launch`. In the mock's terminal, type a condition (`silent`, `unreachable`, `notReady`, …) or `tick overview,alerts` to drive live and degraded states. Add `-PulseDebugTimelinePausedOffset 172800` to start the Timeline paused two days back, which reaches the out-of-history state.

## Opening a Monitoring Screen from Code or a Notification

Build links with `MonitoringRouteGrammar` and open them through the foundation `Router`. Never concatenate `pulse://open/…` strings yourself. The grammar bounds and percent-encodes every value, and `parse(encode(r)) == .success(r)` is tested.

### From a push payload (`ios-notifications`)

```swift
import AppShell
import MonitoringCore

@MainActor
func openPushTarget(screen: String, fingerprint: String?, server: ServerID, router: Router) {
  switch MonitoringRouteGrammar.pushRoute(screen: screen, fingerprint: fingerprint) {
  case .home:
    router.open(path: "home", server: server, params: [:], origin: .inApp(operatorInitiated: true))
  case .route(let route):
    let (path, params) = MonitoringRouteGrammar.encode(route)
    router.open(path: path, server: server, params: params, origin: .inApp(operatorInitiated: true))
  }
}
```

A notification tap is operator-initiated, so the router may switch servers without asking (the switch is always visible). `pushRoute` sends a valid alert fingerprint to alert detail. A missing or malformed fingerprint goes to the Firing list, and any other screen to Overview. Alert detail handles an alert that has already resolved: it shows **no longer active**, with the last-seen alert when this session saw one.

### As a URL (widgets, `ios-glance`)

```swift
import MonitoringCore

let url = MonitoringRouteGrammar.url(
  for: .timeline(range: .h6, selected: "host:web01"),
  server: serverID.description)
// pulse://open/timeline?range=6h&sel=host:web01&server=<uuid>
```

`url(for:server:)` returns `nil` when the URL would exceed 2,048 bytes. Fall back to the section without filters in that case.

### Behaviour to rely on

- **Detail links** (`alert`, `target`) push the detail over Alerts or Estate.
- **List links** (`alerts`, `estate`, `timeline`) *replace* that section's tab and filters. A link with no filters clears them. A Timeline link also resumes live mode.
- **A link for another server** asks before switching unless it was raised in-app by the operator. Its list parameters are held for 10 seconds (`MonitoringTiming.routeIntentHold`) and apply only if that server's session is built within the hold.
- **A rejected parameter** shows "Couldn't open link" and lands on Overview. Only the parameter name is logged.

## Reusing the Logic Without Screens

`MonitoringCore` depends only on `Foundation` and `PulseKit`, so a widget or Live Activity extension can link it directly and compute exactly what the app shows:

```swift
import MonitoringCore
import PulseKit

struct GlanceModel {
  let worst: TargetStatus
  let firing: Int
  let firingIsCurrent: Bool
  let mayBeIncomplete: Bool

  init(_ snapshot: OverviewSnapshotV2) {
    let health = OverviewSummary.health(snapshot)
    worst = health.worst                      // .unknown for an empty estate, never .ok
    firing = health.firingCount
    firingIsCurrent = health.alertsPart.isCurrent
    mayBeIncomplete = ListCompleteness.mayBeIncomplete(count: snapshot.alerts.count,
                                                       cap: ContractLimits.overviewAlerts)
  }
}
```

Rules for consumers:

- Respect `PartState`. When `alertsPart` isn't `.current`, say the count may be out of date. Never show it as a confident zero.
- Map `TargetStatus` and `SeverityKey` through `StatusTables` in `AppShell`, which gives colour, icon and text together. If an extension can't link `AppShell`, use the same status labels and keep icon and text alongside colour.
- Format absolute times with `EstateClock(timezone:fallback:)` from the snapshot's estate header, and show `EstateClock.fallbackMarker` when `showsFallbackMarker` is set.

## Hosting a Monitoring Screen in Another Surface

Every root and detail view is a `public struct … : View` that reads `MonitoringCoordinator`, `ConnectionStore` and `Router` from the environment:

```swift
import AppShell
import ConnectionStore
import MonitoringCore
import Monitoring
import SwiftUI

struct AlertSheet: View {
  let fingerprint: String
  @Environment(MonitoringCoordinator.self) private var coordinator

  var body: some View {
    NavigationStack {
      AlertDetailView(fingerprint: fingerprint)
    }
  }
}
```

- Inside the app, the environment already carries all three objects. Elsewhere, inject them with `.environment(…)` and call `await coordinator.activeServerChanged()` from a `.task(id: store.active?.id)`, as `MonitoringHost` does.
- Use the coordinator returned by `MonitoringModule.install`. Don't create a second `MonitoringCoordinator`: two coordinators mean two sessions fetching the same views.
- Screens need a `NavigationStack` ancestor, and `.monitoringDestinations()` applied once at that stack's root, to push detail. Apply it outside anything that is rebuilt when the server changes; the registered section roots get it from `MonitoringHost`.

## Extending Monitoring

### Where code goes

| Change | Location | Notes |
|---|---|---|
| A new ordering, filter, status rule or text derived from wire data | `MonitoringCore/<area>/` | Pure static function or value type; no SwiftUI, `OSLog` or `Observation` (`MonitoringCoreImportTests`) |
| A new section on an existing screen | `Monitoring/<Section>/` | Derive with MonitoringCore; memoise with `DerivationMemo`/`HeldDerivation` if the derivation is non-trivial |
| A user-visible string | `Monitoring/Strings/MonitoringStrings.swift` + `Resources/Localizable.xcstrings` | `MonitoringStringsCatalogTests` keeps them in sync |
| A status shown on screen | `StatusUI/StatusTables.swift` | Monitoring may not choose colours (`MonitoringToneSourceTests`, `ToneUsageTests`) |
| A new link | `MonitoringCore/Links/` + `Monitoring/Routes/` | See below |

### Adding a derivation that mirrors the web

1. Implement the function in `MonitoringCore` with the web's semantics.
2. Add the web function to `scripts/ios/monitoring-parity.ts`, importing it in place from `apps/web` (an `export`-only edit in `apps/web` is allowed if the symbol isn't exported). Project its output to identities, keys, counts and strings.
3. Regenerate and commit both parity files:
   ```bash
   bun run ios:monitoring-parity
   bun run ios:monitoring-parity --check   # exits 1 when stale
   ```
4. Add a `WebParityTests` case that decodes the new key and asserts the Swift output. If iOS deliberately differs from the web, assert the difference explicitly and record it.

### Adding a list or a list section

Use `ContentState.decide` for the list's state, a specific `EmptyReason`, the part's `PartState` for its marker, and `ListCompleteness` with a `ContractLimits` cap if the contract caps the list. A list must never say "nothing here" for non-current data.

### Adding a fetch

Don't call `PulseClient` from a view. Current views belong in a `ViewStore` on the session. Anything else time-series belongs in a `HistoryLoader`, obtained with `session.history(spec)`, with `appear()`/`disappear()` driven by the chart's visibility. Both enforce the server, reader and staleness guards and record failures in the read-failure log. New reads go on `MonitoringReader` so tests can stub them.

### Adding a route

1. Add the case to `MonitoringRoute`, the path to `MonitoringRouteGrammar.Path` (and `Path.all`), and its `parse`/`encode` arms with bounded validation. `RouteParameterError.name` must be a key, never input text.
2. Map it in `MonitoringRoutes.resolve`. A detail route returns a `RouteDestination` path of `MonitoringDestination` and `.supersede`. A list route returns the section and `.post(RouteIntent, server:)`, and the section root applies it in `RouteIntentApplication`.
3. Add round-trip and rejection cases to `MonitoringRouteGrammarTests`, handler cases to `MonitoringRoutesTests`, a `RouteUITests` case, and a row to the "Deep links" table in `apps/ios/README.md`.

## Testing

| Suite | Runs | Covers |
|---|---|---|
| `MonitoringCoreTests` (`swift test --package-path apps/ios/Packages/PulseKit`) | macOS host | Every derivation, the route grammar, `WebParityTests` against `web-monitoring-parity.json`, `FixtureCoverageTests`, `TimingBudgetTests` at contract-cap sizes |
| `MonitoringTests` | Simulator (Verify plan) | `ViewStore`, `HistoryLoader`, coordinator and session lifecycle, client resolution, route inbox and handlers, preferences, announcer, copy and tone parity, log scan |
| `PulseUITests/Monitoring/*` | Simulator (Verify plan) | Each screen end-to-end against the in-process mock: live updates, server switch, history errors, badge, routes, request discipline, max-size lists |
| `MonitoringScrollPerformanceTests` | Device, `Performance` plan only | Scroll hitch ratio ≤ 5 ms/s on every list at its cap (manual release step) |
| `tests/ios/monitoring-parity.test.ts` | `bun test` | The parity files are fresh |

Unit-test doubles live in `Packages/PulseApp/Tests/MonitoringTests/Support/`. `StubReader` is a scriptable `MonitoringReader`. `ViewStoreHarness` and `FakeHistoryHost` build stores and loaders over a fake `MonitoringStoreContext`. `TestPayloads` provides fixtures. Inject a `TestClock` from `PulseTestSupport` for timers, overloaded retries and the route hold.

UI tests drive the mock through `MockHarness`: `select(scenario:for:)` serves a named fixture for one operation, and `overrideBody(_:for:)` serves an arbitrary body. Use them rather than adding fixtures for one-off cases.

Run everything with `bun run verify:ios`. `apps/ios/scripts/verify --build-only` is the type check, and `--smoke` is a fast end-to-end check that never counts as acceptance.

## Troubleshooting

| Symptom | Likely cause |
|---|---|
| A screen spins forever | No `MonitoringCoordinator` in the environment, or nothing called `activeServerChanged()`, so there is no session. Also expected while the server answers `NOT_READY` |
| A value never appears after a server switch | The response came from the previous server's reader and was dropped by the apply check. A new fetch on the new session is required |
| A chart shows nothing and never retries | The failure is `targetNotFound`, `notApplicable` or `omitted` (not retryable), or the chart was removed because the server doesn't know the query |
| A chart stops refreshing | It is off screen, the app is backgrounded, the connection isn't `.live`, or the Timeline is paused. All of these are intended |
| A list link's filters didn't apply | A newer link or a detail link superseded it, or it was for another server and the switch took longer than 10 s |
| `ImportRulesTests` or `MonitoringCoreImportTests` fails | A forbidden import: `SwiftUI`/`OSLog`/`Observation` in MonitoringCore, or `UIKit`/`Onboarding`/`Settings`/`Diagnostics`/`DebugSupport`/`PulseMock` in Monitoring |
| `bun test` fails on `monitoring-parity` | A pinned web model or contract fixture changed. Run `bun run ios:monitoring-parity` and commit both JSON files |
