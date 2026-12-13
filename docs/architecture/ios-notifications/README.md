# iOS Notifications

iOS Notifications adds push notifications to the Pulse iPhone app. The phone pairs with **one** saved server, the push server, by redeeming a one-time pairing token from a connect link. It then registers its APNs device token with that server, which sends alert notifications through APNs. A notification can be **firing**, **resolved**, a **summary** of several changes, or a **test**. Tapping one opens alert detail, the Firing list or Overview through the same `pulse://open/…` routes the monitoring screens use. The app badge counts firing alerts, and Settings > Notifications shows the status, the per-severity switches and the device's pairing.

The phone never decides what is sent. The server applies the severity switches, and the phone only changes its own registration: it can pair, re-pair, move push to another server, or turn push off. It handles no silent pushes.

The feature lives in three Swift package targets inside `apps/ios`. All three are private to the app; none is published.

| Target | Package | What it holds |
|---|---|---|
| `NotificationsCore` | `apps/ios/Packages/PulseKit` | Pure logic: the registration reducer (`RegistrationMachine`), payload interpretation (`PayloadInterpreter`), status resolution (`StatusResolver`, `NotificationStatus`), delivery attribution (`PushEpochLog`), error mapping (`RefusalMapping`), `DisplayName`, `BadgeCount` and `NotificationCategoryID`. Imports only `Foundation` and `PulseKit`; builds and tests on macOS. |
| PulseKit `Push/` | `apps/ios/Packages/PulseKit` (in the `PulseKit` target) | Wire types and calls: `PushPayload`, `PairingRedeemRequest`, `DeviceRegistrationRequest`, `NotificationPreferences`, the `PulseClient` methods `redeemPairing(_:)`, `putDevice(_:credential:)` and `deleteDevice(credential:)`, `PushLimits` and the redacting `DeviceCredential`. |
| `Notifications` | `apps/ios/Packages/PulseApp` | Runtime and screens: `NotificationsModule`, `NotificationsCoordinator`, `NotificationsEntryPoint`, `PushController`, `PairingFlow`, `TapRouter`, `BadgeController`, `BackgroundRefresh`, `PairingStore`, `PushDefaultsStore`, `DeviceIdentityProvider`, the platform seams (`NotificationsPlatform`) and the Settings, Diagnostics and pairing views. |

The app target wires it in `apps/ios/Pulse/`: `PulseAppDelegate.swift` forwards the launch, APNs and background callbacks, `AppComposition.swift` installs the module, and `DebugNotifications.swift` holds the Debug-only stubs and fixture injector.

## Quick Start

Run the mock server with the push capability on, and launch a Debug build against it with a stub APNs token and a granted permission. An unsigned simulator build gets no real APNs token, so the stub stands in for it:

```bash
# Terminal 1: serve the contract fixtures on 127.0.0.1:8787, with the push routes answering
swift run --package-path apps/ios/Packages/PulseKit pulse-mock --port 8787 --push-capability

# Terminal 2: launch the installed Debug app in a booted simulator
SIMCTL_CHILD_PULSE_CONTRACT_DIR="$PWD/contract" \
xcrun simctl launch booted com.example.pulse \
  -PulseDebugMockServer http://127.0.0.1:8787 \
  -PulseStubAPNsToken 0000000000000000000000000000000000000000000000000000000000000000 \
  -PulseStubNotificationPermission granted
```

`PULSE_CONTRACT_DIR` is needed only by the fixture injection below; `SIMCTL_CHILD_` passes it into the app's environment.

Pair the mock. A connect link can't name a loopback, plain-HTTP server, so Debug builds accept a pair link that hands a token straight to the pairing flow for the saved server at an index (in saved order). The token below is the 22-character placeholder the UI tests use:

```bash
xcrun simctl openurl booted 'pulse://debug/pair?server=0&pair=AAAAAAAAAAAAAAAAAAAAAA'
```

Confirm **Turn On** in the sheet. Settings > Notifications then shows "On for" the mock's name. In the mock's terminal, `push off` withdraws the capability and `revoke on` makes the next registration answer 401, so you can see the suspended and removed states. To make a single operation fail, restart the mock with `--scenario pairing-redeem=rate-limited` or `--scenario device-register=unauthorized`.

Post a notification. In the running Debug app, the debug notify link posts a push-payload fixture as a local notification, and needs no signing:

```bash
xcrun simctl openurl booted 'pulse://debug/notify?scenario=firing-critical'
```

To go through the system's remote-notification path instead, send the fixture with `simctl push`:

```bash
apps/ios/scripts/simulate-push firing-critical     # or resolved, summary-mixed, test, …, or a path to a JSON file
```

The script reads `contract/fixtures/push-payload/<scenario>.json`, refuses a payload over 4,096 bytes, and targets `PULSE_BUNDLE_ID` (default: the Pulse scheme's Debug bundle id). If nothing arrives on an unsigned build, sign with `PULSE_CODE_SIGN_ENTITLEMENTS` as the [iOS app README](../../../apps/ios/README.md) describes.

Verify everything (`NotificationsCore` on the host, the `Notifications` and UI tests on a simulator):

```bash
bun run verify:ios                                         # apps/ios/scripts/verify
swift test --package-path apps/ios/Packages/PulseKit       # NotificationsCoreTests and the other PulseKit suites, fast
```

Work out where a notification tap goes, without any UI (what `TapRouter` builds on):

```swift
import Foundation
import NotificationsCore

func tapTarget(userInfo: [AnyHashable: Any], deliveredAt: Date) -> String {
  let note = PayloadInterpreter.interpret(userInfo: userInfo, deliveredAt: deliveredAt)
  switch note.destination {
  case .alert(let fingerprint): return "alert detail for \(fingerprint)"
  case .invalidAlert(let hasSnapshot): return hasSnapshot ? "payload-only sheet" : "Overview"
  case .alerts: return "Firing list"
  case .home: return "Overview"
  }
}
```

## Key Concepts

### One push server

At most one saved server receives push at a time. Its pairing lives in two Keychain attachments on that server: `push/credential`, the device credential, and `push/pairing`, a JSON record with the device id, display name, preferences and registration state. Pairing a second server is a **move**. The app releases the old server first (a best-effort `DELETE /api/push/device`), and if that fails it keeps a warning that the old server may still send. Pairing the same server again is a **re-pair**. `RegistrationMachine.pairingMode(for:current:)` decides which one a token means.

### One reducer, one lane

`RegistrationMachine.reduce(_:_:)` is a pure reducer from `PushState` and a `PushEvent` to a new state and an ordered list of `PushEffect`s. Releases come before acquisitions, and network work (`redeem`, `register`) comes last. `PushController` runs the reducer and executes its effects on a serial lane, one job at a time. Every push-state change goes through it. A `generation` counter fences jobs: a job that finds the generation changed after an `await` stops without writing. Removing the server runs outside the lane, so it never waits behind a registration.

### Credentials never leave their box

`DeviceCredential` prints and reflects as `<redacted>` and gives up its value only through `revealForAuthorization()`, for the `Authorization` header. The pairing token is held once, taken once and never logged. `DeviceIdentityProvider` hands the credential only to callers asking about the push server, and reads it from the Keychain on every call.

### Status is resolved, not stored

`StatusResolver.resolve(_:)` turns a `StatusInputs` snapshot (pairing, permission, capability, registration state, last refresh, pending notices) into one `NotificationStatus`: `removedByServer`, `needsPermission`, `unavailableOnServer`, `registrationFailed`, `refreshOverdue`, `preferencesPendingSync`, `settingUp`, `on` or `off`. The first case that applies wins. A registration whose last success is more than 14 days old (`StatusResolver.overdueAfter`) is overdue. The Settings row, the Settings section indicator and Diagnostics all show the same resolved value, as a tone with an icon and text.

### Payloads are untrusted

`PayloadInterpreter.interpret(userInfo:deliveredAt:)` never fails. An unknown kind, severity, status, screen, category or interruption level falls back to a safe value and is recorded in `fallbacks`. Text is cut to the contract's byte limits on scalar boundaries. A fingerprint must match `PushLimits.fingerprintPattern` before it can route. A payload that doesn't decode opens Overview.

### Taps are attributed to the server that sent them

`PushEpochLog` keeps the last 16 changes of push server (`PushEpoch`). `PushEpochLog.attribute(deliveredAt:epochs:current:saved:)` decides whether a delivered notification came from the current push server, a former one, or a time when push was off. Only a tap from the current push server, while it is reachable, routes into live data. A tap from a former server, or from the push server while it is unreachable, opens a sheet showing only what the payload carried. A cold-launch tap waits up to `Timing.tapReadinessHold` (1.5 s) for start-up before it is released anyway.

### The badge follows the server, then corrects itself

The server sets the badge in each payload. When the push server's alerts are read, `BadgeController` recomputes it with `BadgeCount.corrected(from:)`: firing alerts, excluding the `DeadMansSwitch` heartbeat, capped at `PushLimits.badgeAlertCap`. The badge is left unchanged unless Alertmanager data is current. Releasing a server (turning push off, moving, re-pairing or a revoke) clears delivered notifications and the badge.

### Registration stays fresh

The app re-registers (`PUT /api/push/device`) when the APNs token or preferences change, when the capability returns, on activation when the last success is older than 24 hours (`Timing.pushActivationRefresh`), and from a background app refresh task scheduled no sooner than 24 hours ahead (`Timing.pushBackgroundRefresh`). A 401 means the server revoked the device: the app deletes the pairing and shows a one-time notice at the next foreground.

## Configuration

Notifications has no configuration file. The build sets the APNs environment: `PULSE_PUSH_ENVIRONMENT` is `sandbox` in `Config/Debug.xcconfig` and `production` in `Config/Release.xcconfig`. It reaches the app as the `PulsePushEnvironment` Info.plist key, and the operator never chooses it. Push signing is opt-in through `PULSE_CODE_SIGN_ENTITLEMENTS` in `Config/Local.xcconfig`.

| Setting | Where | Value |
|---|---|---|
| Background task identifier | `BGTaskSchedulerPermittedIdentifiers` in `Info.plist`, `NotificationsPlatform.backgroundTaskIdentifier(bundleID:)` | `<bundle id>.push-refresh` |
| Background mode | `UIBackgroundModes` in `Info.plist` | `fetch` |
| Severity switches | `NotificationPreferences` in the `push/pairing` record, sent with every registration | `critical`, `warning`, `info`; all on for a new pairing |

Fixed timings (`Timing` in PulseKit):

| Constant | Value | Meaning |
|---|---|---|
| `pushWriteTimeout` | 10 s | Timeout for redeem, register and remove |
| `apnsTokenWait` | 5 s | How long registration waits for the APNs token |
| `tapReadinessHold` | 1.5 s | How long a tap waits for start-up before it is released |
| `pushActivationRefresh` | 24 h | Activation re-registers when the last success is older |
| `pushBackgroundRefresh` | 24 h | Earliest begin of the background refresh |

Stored state outside the Keychain is one `UserDefaults.standard` key, `pulse.notifications.v1`. It holds JSON with the epoch log, pending warnings, the pending removed notice, the last background run and the last applied badge read. It holds nothing secret and is declared in `PrivacyInfo.xcprivacy` under reason `CA92.1`.

Debug builds accept these launch arguments. Release builds don't compile the parser.

| Argument | Value | Effect |
|---|---|---|
| `-PulseStubAPNsToken` | lowercase hex, 64–200 characters | Delivered as the APNs token instead of asking Apple |
| `-PulseStubNotificationPermission` | `notDetermined`, `granted`, `denied`, `alertsOff`, `timeSensitiveOff` | The permission the app reads; asking grants unless `denied` |
| `-PulseDebugInjectNotification` | a push-payload scenario, e.g. `firing-critical` | Posts that fixture as a local notification after start. Repeatable. Needs `PULSE_CONTRACT_DIR` |
| `-PulseDebugBGRefreshNow` | none | Runs the background refresh handler once after start |
| `-PulseDebugStickyArguments` | none | Keeps this launch's debug arguments for the next launch that has none, such as a launch from a notification tap |
| `-PulseDebugSeedPushStatus` | a status key, e.g. `refreshOverdue` | Seeds the push records for that status for the first saved server before start |
| `-PulseDebugDelayNotificationsStart` | milliseconds, 1–60000 | Delays the end of start-up, to test taps and pair links that arrive early |

`pulse://debug/pair?server=<index>&pair=<token>` and `pulse://debug/notify?scenario=<name>` work in Debug only. A Release build treats them as unknown links.

## When to Use

- Use `NotificationsCore` for any notification decision that doesn't need the system: interpreting a payload, attributing a delivery, resolving the status, recomputing the badge or validating a display name. A later extension or widget can use it, because it imports neither `UserNotifications` nor `UIKit`.
- Use the `Notifications` module to host the feature in the app. Call `NotificationsModule.install(store:onboarding:router:monitoring:notices:otherModalPresented:platform:)` once after Monitoring is installed, fill `NotificationsEntryPoint.shared`, and call `start()` from start-up.
- Use `DeviceIdentityProvider.changes()` to learn when this device's push identity is enabled, moved, revoked or turned off, and stop using the credential at that moment.
- Use `register(categoryContributor:)` on `NotificationsCoordinator` with a `NotificationCategoryContributor` to add notification actions to the four `NotificationCategoryID` categories.
- Inject a `NotificationsPlatform` to replace the notification center, the remote registrar, the background scheduler, device info and the clocks in tests.

## When Not to Use

- Don't call `redeemPairing`, `putDevice` or `deleteDevice` yourself. Go through `PushController`'s lane, which keeps one registration in flight and fences stale jobs.
- Don't read `push/credential` or `push/pairing` directly, and never log a token or credential. Use `DeviceIdentityProvider`.
- Don't route a notification tap by hand or build `pulse://open/…` strings. `TapRouter` applies attribution and the readiness hold first.
- Don't map a `NotificationStatus` to a colour in a view. Use the status table, which pairs tone, icon and text.
- Don't use it for silent or background-content pushes, for more than one push server, or for server-side push setup, which lives on the Pulse server.

## Further Reading

- [Architecture](./architecture.md): module split, start-up order, the registration machine and lane, delivery and attribution, badge and background refresh
- [API Reference](./api-reference.md): public types and functions in `NotificationsCore`, PulseKit `Push/` and `Notifications`
- [Integration Guide](./guides/integration.md): wiring the module, consuming the device identity, adding category actions and testing with the mock
- [iOS Monitoring](../ios-monitoring/README.md): the detail routes notification taps open
- [iOS app README](../../../apps/ios/README.md): mock server, verify script, debug launch arguments and the manual device round trip
