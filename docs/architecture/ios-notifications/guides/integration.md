# Integration Guide

This guide covers wiring iOS Notifications into the app, using it from other iOS features, and testing and troubleshooting it. `AppComposition` already installs the module, so most work either *consumes* its public surface (the device identity, the status and the category identifiers) or adds behaviour inside `Packages/PulseKit/Sources/NotificationsCore/`, `Packages/PulseKit/Sources/PulseKit/Push/` and `Packages/PulseApp/Sources/Notifications/`. For the design behind it, see [Architecture](../architecture.md). For every public type, see [API Reference](../api-reference.md).

## Run It Locally

```bash
# Mock server that advertises push and serves the three push routes
swift run --package-path apps/ios/Packages/PulseKit pulse-mock --port 8787 --push-capability

# Make one push operation answer with a particular fixture or synthesized scenario
swift run --package-path apps/ios/Packages/PulseKit pulse-mock --push-capability \
  --scenario device-register=unauthorized --scenario pairing-redeem=rate-limited
```

Launch the Debug app against the mock with a stub APNs token and a granted permission. Unsigned simulator builds get no real APNs token, so the stub stands in for it:

```bash
xcrun simctl launch booted com.example.pulse \
  -PulseDebugMockServer http://127.0.0.1:8787 \
  -PulseStubAPNsToken 0000000000000000000000000000000000000000000000000000000000000000 \
  -PulseStubNotificationPermission granted
```

Replace `com.example.pulse` with your `PULSE_BUNDLE_ID` from `Config/Local.xcconfig`. A connect link can't name a loopback, plain-HTTP mock, so pair the saved server through the Debug pair link (server index `0` is the first saved server, and the token is the 22-character placeholder):

```bash
xcrun simctl openurl booted "pulse://debug/pair?server=0&pair=AAAAAAAAAAAAAAAAAAAAAA"
```

In the mock's terminal, type `push off` / `push on` to withdraw or restore the capability, and `revoke on` to make `PUT` and `DELETE /api/push/device` answer 401. `status` shows both switches, and `requests` lists what the app sent (never bodies).

## Wiring the Module into the App

The wiring lives in `apps/ios/Pulse/`. You only touch it when you add a dependency to `NotificationsModule.install` or a new app-level hook.

### Install order

`AppEnvironment.make()` builds the graph in this order:

1. `ConnectionStore`, then `OnboardingCoordinator`. The pairing flow attaches to `onboarding.broker` to claim the `pair` connect-link parameter.
2. `MonitoringModule.install(…)`. Notifications takes the returned `MonitoringCoordinator`, which the badge reads for the firing count, so Monitoring must be installed first.
3. `NotificationsModule.install(store:onboarding:router:monitoring:notices:otherModalPresented:platform:)`. It builds every collaborator, registers `PushRemovalParticipant` with the store, attaches the pairing claim and the APNs sink, and arms capability observation. It performs no network or Keychain I/O.
4. `NotificationsEntryPoint.shared.fill(notifications)`, at once, so an APNs token, a tap or a background task the delegate already received is handed over.
5. The Settings section, registered with the Notifications contributions (see [Showing status in Settings](#showing-status-in-settings)).
6. `router.connectLinkHandler`, which calls `notifications.yieldPairing { … }` so a connect link first takes down an open pairing sheet.
7. `notifications.setPresentationGate { … }`, once `AppEnvironment` exists, so the payload sheet waits while the add-server flow or a connect-link confirmation is up, or while the current screen's own sheet is closing for it (`router.isClosingScreenPresentations`).

```swift
import Monitoring
import Notifications

let notifications = NotificationsModule.install(
  store: store, onboarding: onboarding, router: router, monitoring: monitoring, notices: notices,
  otherModalPresented: { [envRef, onboarding] in
    (envRef.value?.isAddFlowPresented ?? false) || onboarding.isPresentingConfirmation
  },
  platform: platform)
NotificationsEntryPoint.shared.fill(notifications)
```

`platform` is `NotificationsPlatform.live` in Release. In Debug it is `DebugNotificationsWiring.platform(for:live:)`, which returns `.live` unless a stub launch argument is set.

### Start-up and scene phase

`AppEnvironment.start()` loads the saved servers and then calls `await notifications.start()`. `start()` locates the pairing, seeds the epoch log, cleans up leftovers, marks readiness, registers the categories, starts the badge and releases any held tap. It is idempotent: a second caller waits for the first run.

`PulseApp` forwards scene phase changes through `AppEnvironment.scenePhaseChanged(to:)`, which calls the store, then Monitoring, then Notifications:

| Phase | Call | What it does |
|---|---|---|
| `.active` | `notifications.sceneBecameActive()` | Re-reads permission, retries unreadable pairings and undeleted devices, requests at most one registration refresh, posts a pending removed notice, refreshes the badge. Arriving before `start()` finishes, it is remembered and run at the end of `start()` |
| `.background` | `notifications.sceneEnteredBackground()` | Submits the next background refresh and stops a badge read in flight |

### APNs callbacks and the app delegate

SwiftUI's `App` has no APNs callbacks, so `PulseAppDelegate` (attached with `@UIApplicationDelegateAdaptor`) forwards three of them to `NotificationsEntryPoint.shared`. The delegate holds no state.

```swift
import Notifications
import UIKit

final class PulseAppDelegate: NSObject, UIApplicationDelegate {
  private let entry = NotificationsEntryPoint.shared

  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
    entry.applicationDidFinishLaunching(registerForRemoteNotifications: {
      application.registerForRemoteNotifications()
    })
    return true
  }

  func application(_ application: UIApplication,
                   didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
    entry.didReceiveAPNsToken(deviceToken)
  }

  func application(_ application: UIApplication,
                   didFailToRegisterForRemoteNotificationsWithError error: any Error) {
    entry.didFailAPNs(error)
  }
}
```

`applicationDidFinishLaunching(registerForRemoteNotifications:)` runs before launch completes, in this order: it sets the notification-center delegate (so a cold-launch tap is not lost), registers the background task launch handler, sets the four base categories with no actions, and asks for the APNs token when the persisted epoch log says push was on. Until `fill` runs, the entry point keeps the latest token or failure and the background task. A tap waits in `PendingResponseBuffer` for up to `Timing.tapReadinessHold` (1.5 s) for `start()` to finish.

The app handles no silent pushes, so don't implement the remote-notification fetch callback.

### Background refresh

While a pairing exists, one background app refresh request stays pending. Its identifier is `<bundle id>.push-refresh`, built by `NotificationsPlatform.backgroundTaskIdentifier(bundleID:)`. Both `Pulse/Info.plist` and `Pulse/Info-Debug.plist` declare it, and the `fetch` background mode:

```xml
<key>BGTaskSchedulerPermittedIdentifiers</key>
<array>
	<string>$(PRODUCT_BUNDLE_IDENTIFIER).push-refresh</string>
</array>
<key>UIBackgroundModes</key>
<array>
	<string>fetch</string>
</array>
```

If you change how the identifier is built, change both plists too. A mismatch makes `BGTaskScheduler` refuse the registration, which logs `push.bg.submit outcome=registerFailed`.

### Entitlements and the push environment

Push signing is opt-in, because unsigned simulator and CI builds carry no entitlements file. `Config/Base.xcconfig` sets `CODE_SIGN_ENTITLEMENTS = $(PULSE_CODE_SIGN_ENTITLEMENTS)` with an empty default. To sign with push, set this in your `Config/Local.xcconfig` (copied from `Config/Local.example.xcconfig`), with a team that has the Push Notifications capability:

```
PULSE_CODE_SIGN_ENTITLEMENTS = Config/Pulse.entitlements
```

`Config/Pulse.entitlements` declares `aps-environment` as `$(PULSE_APS_ENVIRONMENT)` and `com.apple.developer.usernotifications.time-sensitive`. Each configuration sets two values that must agree:

| xcconfig | `PULSE_APS_ENVIRONMENT` (entitlement) | `PULSE_PUSH_ENVIRONMENT` (`PulsePushEnvironment` Info.plist key) |
|---|---|---|
| `Debug.xcconfig` | `development` | `sandbox` |
| `Release.xcconfig` | `production` | `production` |

`NotificationsPlatform.live` reads `PulsePushEnvironment` and sends it at registration. A missing or invalid value fails an assertion in Debug (then uses `.sandbox`) and becomes `.production` in Release.

### Sheets

The pairing sheets and the payload-only sheet are presented by one modifier, attached once in `PulseApp`:

```swift
import Notifications
import SwiftUI

RootView { OnboardingRoot() }
  .modifier(NotificationsPresentations(notifications: env.notifications))
```

Feed `notifications.isPresentingModal` into `router.isAppModalPresented`, as `PulseApp` does, so routes are held while a notification sheet is up.

A sheet or dialog that a section or detail presents itself is not held for: it closes. Put `.closesForAppRoutes()` on the sheet's content, or `.closesForAppRoutes(isPresented:)` beside an alert or confirmation dialog, or it will stay on top of the screen a tap opens. A sheet over the tab shell takes `.holdsAppRoutesWhileOnScreen()` instead.

## Using Notifications from Another Feature

`ImportRulesTests` forbids every foundation and monitoring module from importing `Notifications` or `NotificationsCore`. Only the app target and later features may depend on them.

### Device identity (`ios-glance`)

`NotificationsCoordinator.identity` is a `DeviceIdentityProvider`. Its `identity` is `nil` while push is off, otherwise a `DeviceIdentity` with the push server, the non-secret `deviceID`, the display name, the resolved `status`, the confirmed `environment` and `lastRefreshAt`. It is `@Observable`, so a view that reads it re-renders.

Subscribe to `changes()` so you stop using a credential the moment it is deleted:

```swift
import ConnectionStore
import Notifications

@MainActor
final class PushIdentityWatcher {
  private var task: Task<Void, Never>?
  private let onCredentialGone: @MainActor (ServerID) -> Void

  init(onCredentialGone: @escaping @MainActor (ServerID) -> Void) {
    self.onCredentialGone = onCredentialGone
  }

  func watch(_ provider: DeviceIdentityProvider) {
    let stream = provider.changes()
    task = Task { @MainActor [onCredentialGone] in
      for await change in stream {
        switch change {
        case .revoked(let server), .turnedOff(let server), .serverRemoved(let server):
          onCredentialGone(server)
        case .moved(let from, _):
          onCredentialGone(from)
        case .enabled, .statusChanged:
          break
        }
      }
    }
  }

  deinit { task?.cancel() }
}
```

Rules for consumers:

- Call `changes()` once per consumer. Each call returns a new stream that keeps the newest 8 changes and finishes when its task is cancelled.
- Call `credential(for:)` each time you need the credential. It answers only for the push server, reads the Keychain on every call and never caches. Read the secret only through `DeviceCredential.revealForAuthorization()`, and never log it.
- Use `NotificationsCoordinator.identity` from the installed coordinator. Don't build a second `DeviceIdentityProvider`.

### Showing status in Settings

Settings can't import Notifications, so the app passes the contributions into `SettingsRoot` when it registers the section:

```swift
import AppShell
import Notifications
import Settings

sections.register(.settings, indicator: { [notifications] in notifications.settingsIndicator }) {
  SettingsRoot(contributions: [notifications.settingsContribution],
               diagnostics: [notifications.diagnosticsContribution],
               rowAccessory: { [notifications] id in notifications.pushServerMarker(for: id) })
}
```

- `settingsIndicator` is `.attention("Notifications need attention")` while `status.isProblem`, else `nil`.
- `settingsContribution` is the Settings › Notifications section (order 100). It is visible when a pairing exists, a removed notice or warning is pending, or a saved server's latest handshake lists `push`.
- `diagnosticsContribution` is the Diagnostics › Notifications section, under the same visibility rule.
- `pushServerMarker(for:)` returns the marker for the push server's row, and `nil` for every other server.

To show the status elsewhere, read `notifications.status` (a `NotificationStatus`). Keep icon and text alongside colour, as `NotificationStatusTable` does.

### Server removal

`NotificationsModule.install` registers `PushRemovalParticipant` with `store.register(removalParticipant:)`. When the operator removes the push server, `ConnectionStore` runs it before it deletes the server's attachments. The participant fences any running push job, makes one `DELETE /api/push/device` bounded by `Timing.removalCleanup`, and then ends push locally. It never mutates the store.

A feature that holds its own per-server state registers its own `ServerRemovalParticipant` the same way, at app start. Participants are never unregistered. A feature that only uses the push credential doesn't need one: it receives `.serverRemoved` from `changes()`.

## Taps and Notification Categories

### How a tap reaches a monitoring route

1. `NotificationDelegate.userNotificationCenter(_:didReceive:withCompletionHandler:)` copies `userInfo`, completes at once and calls `PayloadInterpreter.interpret(userInfo:deliveredAt:)`. It logs `push.payload.decode`.
2. `PendingResponseBuffer` holds the response until `start()` finishes, or until the 1.5 s readiness hold expires.
3. The coordinator attributes the notification to a server by its delivery date (`PushEpochLog.attribute`), so a notification from a previous push server is never opened against the current one.
4. `TapPlanner.plan` decides the route and any sheet, and `TapRouter.handle` raises it through the foundation `Router` with `.inApp(operatorInitiated: true)`. It logs `push.tap kind=… attribution=… action=…`.

| Interpreted destination | Push server live | Route |
|---|---|---|
| `.alert(fingerprint:)` | yes | `alert` with `fp=<fingerprint>` on the push server |
| `.alert(fingerprint:)` | no | Payload-only sheet, then a handoff to `alert` once the server is reachable |
| `.invalidAlert` | either | `home`, or the payload-only sheet when the push server isn't live and a title exists |
| `.alerts` | either | `alerts` (Firing tab, no filters) |
| `.home` | either | `home` |

The planner only produces the paths `alert`, `alerts` and `home` and the key `fp`. `RouteLiteralParityTests` pins them to `MonitoringRouteGrammar.Path` and `MonitoringRouteGrammar.Key`, and to the foundation's built-in `home`. Monitoring owns what those routes show. See the [iOS Monitoring integration guide](../../ios-monitoring/guides/integration.md) for alert detail and an alert that has already resolved.

### Adding actions to a category

The four category identifiers in `NotificationCategoryID` (`PULSE_ALERT_FIRING`, `PULSE_ALERT_RESOLVED`, `PULSE_ALERT_SUMMARY`, `PULSE_TEST`) are a fixed contract. Attach actions to them with a `NotificationCategoryContributor` rather than registering categories yourself:

```swift
import Notifications
import NotificationsCore
@preconcurrency import UserNotifications

struct OpenAlertsAction: NotificationCategoryContributor {
  func actions(for category: NotificationCategoryID) -> [UNNotificationAction] {
    guard category == .alertSummary else { return [] }
    return [UNNotificationAction(identifier: "pulse.openAlerts", title: "Open Alerts", options: [.foreground])]
  }
}

// In AppEnvironment.make(), after NotificationsModule.install:
notifications.register(categoryContributor: OpenAlertsAction())
```

`register(categoryContributor:)` re-sets all four categories at once with every contributor's actions, in registration order. An action identifier that a contributor already used is dropped and logged at fault level as `push.category.duplicateAction`. At launch the entry point sets the categories without actions, and `start()` sets them again with the contributors, so register in `make()`, before `start()`.

A tap on a contributor's action arrives as `ResponseAction.custom(identifier)` and is routed like an ordinary tap. To give it different behaviour, handle it in `NotificationsCoordinator.handleReleased(_:_:)` before it reaches the tap router.

### Adding a category or a payload kind

Categories and kinds come from the push payload contract, so a new one starts there:

1. Add the value to the push wire types in `packages/web-data/src/wire/push.ts`, then follow the contract change rules in `AGENTS.md`: run `bun run contract:gen`, commit all of `contract/**` and bump `CONTRACT_VERSION`. Add a `push-payload` fixture for the new value.
2. Add the case to `PushCategory` or `PushKind` in `Packages/PulseKit/Sources/PulseKit/Push/PushModels.swift`. Both decode as `OpenEnum`, so an older build treats the new value as unknown rather than failing.
3. For a category, add the case to `NotificationCategoryID` and its arm to the hand-written `init?(_:)` switch. `CategoryParityTests` checks that the raw values equal `PushCategory`'s, in order, and that the initializer never uses `init(rawValue:)`.
4. For a kind, add a case to `InterpretedKind` and decide its destination in `PayloadInterpreter.destination(kind:pulse:hasTitle:fallbacks:)`. Then add its name to `NotificationDelegate.logName(_:)`. Both switches are exhaustive, so the compiler lists every place to change.
5. If the new kind needs a new route, add it to the monitoring grammar first (see "Adding a route" in the monitoring guide), then map it in `TapPlanner.plan`.
6. Add cases to `PayloadFixtureTests` and `TapPlannerTests`.

`NotificationsCore` stays pure: `ImportRulesTests` forbids it from importing `SwiftUI`, `UIKit`, `OSLog`, `Observation`, `UserNotifications`, `BackgroundTasks`, `AppShell`, `ConnectionStore` and the monitoring modules.

## Testing

| Suite | Runs | Covers |
|---|---|---|
| `NotificationsCoreTests` (`swift test --package-path apps/ios/Packages/PulseKit`) | macOS host | Payload interpretation against every `push-payload` fixture, category parity, status precedence, the registration machine, epoch attribution, refusal mapping |
| `PulseKitTests` (same command) | macOS host | Push wire models and fixtures, the push client calls, `PushLimits` |
| `PulseMockTests` (same command) | macOS host | The mock's push routes and scenarios |
| `NotificationsTests` | Simulator (Verify plan) | Coordinator start-up and scene hooks, the push controller and lane, pairing, taps, the badge, background runs, removal, Settings and Diagnostics sections, secret and source scans |
| `PulseUITests/Notifications/*` | Simulator (Verify plan) | Pairing, delivery, taps, Settings and the indicator, Diagnostics, notices, and the push lifecycle against the in-process mock |

### Unit-test harnesses

The doubles live in `Packages/PulseApp/Tests/NotificationsTests/Support/`, except `StubPlatform`, which lives in `Sources/Notifications/Platform/StubPlatform.swift` (Debug only) because the Debug app uses it too.

- `PushMockHarness.start(scenarios:capability:pushHold:registrar:clock:nickname:extraServers:)` starts a push-capable `MockServer` on loopback, an in-memory `ConnectionStore` that allows exactly its host and port, and a `PushController` over them with a stub platform. `seedAndLocate()` seeds the placeholder pairing and locates it as start-up would. `events` and `published` record what the controller's hooks saw. The wall clock is fixed at `PushMockHarness.now`.
- `CoordinatorHarness.start(…)` builds a full coordinator through `NotificationsModule.install` over a `PushMockHarness`. Its `seed` closure runs before install, so you can write a pairing or `PushDefaults` first (`seedDefaults(_:_:)`). `drain()` waits for queued lane jobs.
- `StubPlatform.make(…)` returns a `NotificationsPlatform` of stubs: `StubNotificationCenterClient` (scriptable permission, records categories, badge values and removals), `StubRemoteRegistrar` (delivers a given token or none), `StubBackgroundScheduler` and `StubDeviceInfo`. Pass a `suiteName` to isolate `UserDefaults`, and remove that suite in teardown. `StubBackgroundTask` records completions and can `expire()`.
- `FailableSecureStore` wraps `InMemorySecureStore`. `failWrites(endingWith:)` and `failReads(endingWith:)` make Keychain calls fail by account suffix, so you can reach the storage-fault paths.

```swift
import Foundation
import NotificationsCore
import PulseKit
import PulseMock
import Testing
@testable import Notifications

@Suite("BackgroundRunExample", .timeLimit(.minutes(1)))
@MainActor
struct BackgroundRunExampleTests {
  @Test("A successful run refreshes once and completes the task once")
  func completesOnceOnSuccess() async throws {
    let h = try await CoordinatorHarness.start(registrar: SilentRegistrar()) { base in
      try PairingFixtures.seedPairing(store: base.store, server: base.serverID, at: PushMockHarness.now)
    }
    defer { Task { await h.stop() } }
    h.controller.setAPNsToken(StubPlatform.placeholderToken, hex: PairingFixtures.apnsTokenHex)
    let task = StubBackgroundTask()
    await h.coordinator.handleBackgroundRefresh(task)
    #expect(task.completions == [true])
    #expect(h.requests(.deviceRegister).count == 1)
  }
}
```

### Mock push routes and scenarios

`PulseMock` serves `POST /api/push/pairings/redeem`, `PUT /api/push/device` and `DELETE /api/push/device`. Select a reply per operation with the `MockOperation` cases `.pairingRedeem`, `.deviceRegister` and `.deviceRemove` (CLI names `pairing-redeem`, `device-register`, `device-remove`). A scenario is either a contract fixture of that operation or a synthesized one:

| Scenario | Operations | Reply |
|---|---|---|
| `redeemed`, `registered` | redeem, register | The success fixture (also the default) |
| `unauthorized`, `push-unavailable` | register, remove | The error fixture (401, 503). Remove borrows the register fixtures |
| `invalid-request`, `payload-too-large`, `push-unavailable` | redeem, register | The error fixture (400, 413, 503) |
| `device-cap-reached`, `pairing-refused`, `rate-limited` | redeem | The error fixture (409, 403, 429). `rate-limited` adds `Retry-After: 60` |
| `push-not-configured` | all three | Synthesized: 405 `METHOD_NOT_ALLOWED`, as when the server has no push |
| `timeout` | all three | Synthesized: holds the reply for `pushHold`, then closes |
| `server-error` | all three | Synthesized: the internal-error envelope |
| `device-removed` | remove | Synthesized: 204 |
| `registered-unknown-environment` | register | Synthesized: echoes the preferences but not the environment, so the app sees an environment it doesn't know |

Two runtime switches sit beside the scenarios: the push capability (off by default, when every push route answers 405) and the revoke switch (on, `PUT` and `DELETE` answer 401). Set them with `--push-capability` and `--revoked` on the CLI, `push on|off` and `revoke on|off` in its terminal, `MockServer.Configuration(pushCapability:deviceRevoked:)` in unit tests, or `MockHarness.setPushCapability(_:on:)` and `setDeviceRevoked(_:on:)` in UI tests. A successful redeem turns the revoke switch off. `MockRequestRecord` keeps non-secret facts about the `Authorization` header and never the credential itself.

### Debug launch arguments

UI tests drive the Debug app through these arguments (all in `DebugLaunchArguments`, all compiled out of Release):

| Argument | Effect |
|---|---|
| `-PulseStubAPNsToken <hex>` | The stub registrar delivers this token instead of asking APNs. Lowercase hex, 64–200 characters. Tests use 64 zeros |
| `-PulseStubNotificationPermission <state>` | The permission the app reads: `notDetermined`, `granted`, `denied`, `alertsOff` or `timeSensitiveOff` |
| `-PulseDebugSeedPushStatus <key>` | Seeds the stored push records for the first saved server before `start()`. One of `NotificationsDebugSeed.knownKeys`: `removedByServer`, `needsPermission`, `unavailableOnServer`, `registrationFailed`, `refreshOverdue`, `preferencesPendingSync`, `settingUp`, `on`, `off` |
| `-PulseDebugInjectNotification <scenario>` | Repeatable. Posts that `push-payload` fixture as a local notification after `start()` |
| `-PulseDebugBGRefreshNow` | Runs the background refresh handler once after `start()` |
| `-PulseDebugDelayNotificationsStart <ms>` | `start()` waits 1–60000 ms before marking readiness, so the tap readiness hold can expire |
| `-PulseDebugStickyArguments` | Keeps this launch's debug arguments for the next launch that has none, such as a cold launch from a notification tap |

The injected scenarios are the `push-payload` fixtures in `contract/index.json` plus two built in code, `debug-undecodable` and `debug-invalid-fingerprint`. The app reads the fixtures from the directory in the `PULSE_CONTRACT_DIR` environment variable, which the UI-test launcher forwards. To inject while the app runs, open `pulse://debug/notify?scenario=<name>`.

`pulse://debug/pair?server=<index>&pair=<token>` hands a pairing token for the saved server at `index` straight to the pairing flow. `NotificationsUI.pairLink(serverIndex:)` builds it with the placeholder token, and `NotificationsUI.deliverPairLink(_:_:)` opens it through the system so the app is not relaunched. Both debug links are consumed in Debug and never reach the router.

### Manual pushes

`apps/ios/scripts/simulate-push` sends a payload to the booted simulator with `xcrun simctl push`. The Debug app must be installed there.

```bash
apps/ios/scripts/simulate-push firing-critical        # contract/fixtures/push-payload/firing-critical.json
apps/ios/scripts/simulate-push path/to/payload.json   # any payload file up to 4096 bytes
PULSE_BUNDLE_ID=com.example.pulse apps/ios/scripts/simulate-push resolved
```

Without `PULSE_BUNDLE_ID`, the script reads the Debug `PRODUCT_BUNDLE_IDENTIFIER` from the `Pulse` scheme. It isn't part of verify and doesn't run in CI.

### Verify

Run everything with `bun run verify:ios` (`apps/ios/scripts/verify`). It runs the host `swift test`, then the Verify plan, which includes `NotificationsTests` and `PulseUITests`. `apps/ios/scripts/verify --build-only` is the type check. `--quick` skips UI tests and `--smoke` runs only `SmokeTests`; neither counts as acceptance. `bun run lint:public-safe` checks that tracked content uses only placeholder hosts.

## Troubleshooting

### Statuses

Settings › Notifications shows one status, resolved by `StatusResolver.resolve(_:)` in precedence order (first match wins):

| Status | Shown as | Means | Fix |
|---|---|---|---|
| `removedByServer` | Removed by the server | The server refused the device credential (401). The pairing is gone | Create a new pairing link in the web UI or CLI and scan it, or dismiss the notice |
| `needsPermission` | Needs permission (iOS Settings) | Permission is denied or not determined, or lock screen, Notification Center and banners are all off | Turn notifications on in iOS Settings. The device stays registered |
| `unavailableOnServer` | Unavailable on this server | The push server stopped advertising `push`, or a push route answered 405 | Re-enable push on the server. The pairing is kept and resumes automatically |
| `registrationFailed` | Registration failed | Never registered, no APNs token, a Keychain write failed, or a token change was not confirmed | Check the cause line in Settings and Diagnostics. Pulse retries on the next activation. On an unsigned simulator build, use `-PulseStubAPNsToken` |
| `refreshOverdue` | Refresh overdue | No successful registration refresh for more than 14 days | Open the app while the push server is reachable, and keep Background App Refresh on |
| `preferencesPendingSync` | Preferences pending sync | Changed severity switches haven't reached the server yet | Reconnect to the push server. The next refresh sends them |
| `settingUp` | Setting up | Paired, first registration in flight | Wait |
| `on` | On for <server> | Registered and healthy | — |
| `off` | Off | No pairing | Pair from the web UI or CLI |

The first five set `isProblem`, which raises the Settings tab's attention indicator. A Time Sensitive permission that is off is a note, never a status.

### Other symptoms

| Symptom | Likely cause |
|---|---|
| No Notifications section in Settings | No saved server's handshake lists `push` and there is no pairing. Start the mock with `--push-capability` |
| A tap opens Overview instead of the alert | The payload's fingerprint was missing or invalid (`fallback` in `push.payload.decode`), or the notification belongs to a former push server |
| A tap shows the payload-only sheet | The push server isn't live yet. The sheet hands off to alert detail once it is reachable |
| `-PulseDebugInjectNotification` posts nothing | `PULSE_CONTRACT_DIR` is unset (`debug.notify.ignored reason=environmentMissing`), the scenario is unknown, or permission was refused (`reason=notAuthorized`) |
| `push.bg.submit outcome=registerFailed` | The background task identifier is not in `BGTaskSchedulerPermittedIdentifiers` |
| `push.entry.refill` fault | `NotificationsEntryPoint.fill` was called with a second, different coordinator. Build the graph once |
| `ImportRulesTests` fails | A forbidden import in `NotificationsCore` or `Notifications`, or a foundation or monitoring module that imports them |
| `NotificationsSecretScanTests` fails | A Notifications source logs a credential, pairing token, APNs token or display name, logs a host without `privacy: .private`, or calls `revealForAuthorization(` outside `Persistence/PairingStore.swift` |

### Logs

Every notifications log line uses `Logger.pulse(.notifications)`: the subsystem is the app's bundle identifier and the category is `notifications`. Lines start with an event name (`push.register.outcome`, `push.unregister.outcome`, `push.tap`, `push.payload.decode`, `push.permission`, `push.capability`, `push.bg.run`, `push.store.fault`, …) followed by `key=value` pairs. They name servers by UUID and show at most the last six hex characters of the APNs token (`tokenSuffix`). They never contain a credential, a pairing token or the display name, and a host appears only with `privacy: .private`.

Stream them from the booted simulator (replace the subsystem with your bundle identifier):

```bash
xcrun simctl spawn booted log stream --level info \
  --predicate 'subsystem == "com.example.pulse" AND category == "notifications"'
```

Most events are logged at info level, so pass `--level info` or you see only notices, errors and faults. Diagnostics › Notifications shows the same facts without logs: push server, device id, status, environment, last refresh, last error, pending sync, permission summary and the last background run.
