# Pulse for iPhone

The Pulse iPhone app. It talks to a Pulse server over the same HTTPS read API and live event stream as the web UI.
Everything here is built with Apple SDKs only; there are no third-party Swift dependencies.

The code is split into two local Swift packages and one Xcode project:

| Path | What it holds |
|---|---|
| `Packages/PulseKit` | `PulseKit` (wire models, client, live event stream, connect-link parsing), `MonitoringCore` (SwiftUI-free monitoring logic: estate health, ordering, filtering), `NotificationsCore` (pure notification logic), `GlanceCore` (what the app and its extensions share: app-group files, saved-server mirror, widget states and links), `PulseMock` (an in-process loopback mock server), the `pulse-mock` executable, and `PulseTestSupport` (test clock, stub URL protocol) |
| `Packages/PulseApp` | `ConnectionStore`, `StatusUI` (tones, status tables, `StatusLabel`), `AppShell` (root, router; re-exports `StatusUI`), `Onboarding`, `Settings`, `Diagnostics`, `Monitoring` (the Overview, Alerts, Estate and Timeline screens), `Notifications`, `Glance` (phone writes, notification actions, widget data and Live Activities), `GlanceWidgetsUI` (the views and intents of the widgets, the control and the Live Activity), `DebugSupport` |
| `Pulse.xcodeproj` | The app target `Pulse`, the extension targets `PulseWidgets` (widgets, Control Center control, Live Activity) and `PulseNotificationService` (the notification service extension), the UI-test targets `PulseUITests` and `PulseReleaseUITests`, the shared scheme `Pulse` and the test plans `Verify`, `ReleaseGuards`, `Screenshots` and `Performance` |
| `Config/` | The xcconfig files. `Local.xcconfig` (yours, gitignored) holds your signing values |
| `scripts/` | `verify` (the gate), `screenshots` (review set), `simulate-push` (manual push helper) and the shared `lib.sh` |

Commands below run from the repository root unless they `cd apps/ios` first.

## Requirements

- macOS 26 or later.
- **Xcode 27**, selected with `xcode-select` (`xcodebuild -version` prints `Xcode 27.…`).
- The iOS 27.0 simulator runtime with an **iPhone 17** simulator (the pinned test destination).
- No Apple account: the simulator build and every test run unsigned.
- bun 1.3.9 is optional. It runs only the public-safe lint stage of `verify`.

## Build and run

Open `apps/ios/Pulse.xcodeproj` in Xcode, pick the scheme **Pulse** and an iPhone simulator, and run. The Debug build
starts on onboarding when no server is saved.

From the command line, compile every target (app, packages, test bundles, Release):

```sh
apps/ios/scripts/verify --build-only
```

## Verify

`bun run verify:ios` is an alias for `apps/ios/scripts/verify`. It works from any directory and passes flags through
(`bun run verify:ios --quick` and `bun run verify:ios -- --quick` are the same).

| Command | Use |
|---|---|
| `bun run verify:ios` | **The gate.** What backlog acceptance criteria, the autonomous loop and CI run. Stages 1–6 |
| `apps/ios/scripts/verify --archive` | The full run, with stage 5 producing an unsigned `.build/Pulse.xcarchive` (what CI runs) |
| `apps/ios/scripts/verify --quick` | Fast inner loop: stages 1–3 without UI tests. **Never counts as acceptance** |
| `apps/ios/scripts/verify --build-only` | Compile everything (including the `pulse-mock` host executable), then the Release artefact checks. Used as the type check |
| `apps/ios/scripts/verify --smoke` (`bun run smoke:ios`) | Toolchain checks, then only `PulseUITests/SmokeTests`: the Debug app against the in-process mock, through to Overview data. The fast end-to-end check. **Never counts as acceptance** |

`--build-only`, `--quick` and `--smoke` cannot be combined with each other, and neither `--quick` nor `--smoke` combines with `--archive`; these are usage errors.

Stages of a full run:

| Stage | What it runs |
|---|---|
| 1 Toolchain and destination | Checks macOS, Xcode ≥ 27 and the simulator destination, and rejects signing literals (`DEVELOPMENT_TEAM`, bundle id) in `project.pbxproj` |
| 2 PulseKit tests on the host | `swift test` for `Packages/PulseKit` on macOS |
| 3 Verify plan on the simulator | Every package test target and `PulseUITests` (smoke, rejection, state walk, settings, accessibility audit, launch performance), with code coverage reported but not gated |
| 4 ReleaseGuards plan (Release) | `ReleaseGuardTests` and `PulseReleaseUITests` built in the Release configuration: debug arguments are inert and only HTTPS is admitted |
| 5 Unsigned Release build and artefact checks | Builds (or with `--archive`, archives) Release, checks the Release Info.plist has no transport-security exception, scans the binary for debug flag strings, and checks the device executable carries no simulated entitlements section, each with the Debug build as the negative control |
| 6 Public-safe lint (tracked) | `bun run lint:public-safe --tracked-only`. Without bun or `node_modules` it prints SKIPPED locally and still passes; with `CI=true` that is an environment failure |

Exit codes: `0` every stage passed; `1` a build, test or check failed (a defect in the change); `2` the environment
or the command line is wrong (not macOS, Xcode too old, simulator not installed, unknown flag). Every other status,
including `xcodebuild`'s own codes and an interrupt, is reported as `1`. A summary with each stage's result and
duration always prints at the end, ending in `verify: PASS` or `verify: FAIL`.

Result bundles are written to `apps/ios/.build/results/<stage>.xcresult` (gitignored). Open one in Xcode
(`open apps/ios/.build/results/verify.xcresult`) to see test failures, logs and coverage.

Environment variables:

| Variable | Effect |
|---|---|
| `PULSE_IOS_DESTINATION` | Replaces the pinned destination `platform=iOS Simulator,name=iPhone 17,OS=27.0` for stages 3 and 4. It must name an installed iOS Simulator (`name=` with optional `OS=`, or `id=`) |
| `PULSE_IOS_VERBOSE=1` | Drops `-quiet` from every `xcodebuild` call |
| `CI=true` | A missing bun or `node_modules` fails stage 6 with exit 2 instead of SKIPPED |

## Local.xcconfig (signing)

Simulator builds and tests need no signing values. For a device build or a TestFlight archive, create your own local
configuration:

```sh
cd apps/ios
cp Config/Local.example.xcconfig Config/Local.xcconfig
```

Then edit `Config/Local.xcconfig`:

| Setting | Value |
|---|---|
| `PULSE_BUNDLE_ID` | A reverse-DNS bundle identifier you control, unique to your Apple team (placeholder `com.example.pulse`) |
| `PULSE_DEVELOPMENT_TEAM` | Your 10-character Apple Developer Team ID, from Xcode > Settings > Accounts (placeholder `ABCDE12345`). Needed only for device builds and archives |
| `PULSE_APP_GROUP` | An App Group identifier registered to your team (placeholder `group.com.example.pulse`), shared by the app and its widget and notification service extensions. The default works for simulator work; set your own for device builds |
| `PULSE_CODE_SIGN_ENTITLEMENTS` | `Config/Pulse.entitlements` to sign with push (`aps-environment`) and Time Sensitive Notifications. Your team needs the Push Notifications capability, and also the App Groups capability, because `Pulse.entitlements` declares the app group. Leave unset for simulator work: every test stubs push |
| `PULSE_WIDGETS_CODE_SIGN_ENTITLEMENTS` | `Config/PulseWidgets.entitlements` to sign the widget extension with the app group. Needs the App Groups capability. Leave unset for simulator work |
| `PULSE_NSE_CODE_SIGN_ENTITLEMENTS` | `Config/PulseNotificationService.entitlements` to sign the notification service extension with the app group. Needs the App Groups capability. Leave unset for simulator work |

Debug builds register in the APNs `sandbox` environment, Release in `production` (`PULSE_PUSH_ENVIRONMENT`). A
Release build installed from Xcode with a development profile still reports `production`; see
`docs/runbooks/ios-testflight.md`.

`Config/Local.xcconfig` is gitignored and never committed. **Never set signing in Xcode's target editor**: that writes
the team and bundle id into `project.pbxproj` as literals, and `verify` stage 1 rejects them. The full TestFlight flow
is in the runbook `docs/runbooks/ios-testflight.md`.

`Config/Simulator.entitlements` is not a signing file. Unsigned simulator builds (`CODE_SIGNING_ALLOWED=NO`, which
every `verify` stage uses) carry no entitlements, so the simulator Keychain would refuse the app; the xcconfigs embed
this file as a linker section in those builds only, so saved servers persist in the simulator. Its app id
`ABCDE12345.com.example.pulse` is a deliberate placeholder: do not change it to your own team or bundle id. Signed
and device builds never include it, and `verify` stage 5 checks that the device Release executable does not.

## Mock server

`pulse-mock` serves the committed contract fixtures as a Pulse server on `127.0.0.1`, so the app can run in the
simulator without a real server:

```sh
swift run --package-path apps/ios/Packages/PulseKit pulse-mock [--port N] [--condition NAME]
```

The default port is 8787. Other options: `--contract-dir PATH`, `--heartbeat SECONDS` (1–60, default 5),
`--control` (enables the `/__mock/*` remote-control routes; off by default), `--scenario OP=NAME` (serves fixture
scenario `NAME` for operation `OP`, for example `--scenario estate=max-size`; repeatable, a later flag for the same
operation wins), `--writes MODE` and `--write-latency MS` (see [Phone writes](#phone-writes-in-the-mock)),
`--push-capability` and `--revoked` (see [Notifications](#mock)), `--no-interactive`, `--help`. Without
`--contract-dir`, the fixtures come from `PULSE_CONTRACT_DIR` when it is set (every test plan sets it), otherwise from
the `contract/` directory found from the source tree. A `PULSE_CONTRACT_DIR` that is set but wrong is an error, with
no fallback. While it runs, type a condition name on standard input to switch to it, `tick` (or
`tick overview,alerts`) to publish a live tick, `writes MODE`, `latency MS`, `follows` (lists the followed
fingerprints, oldest first), `push on|off`, `revoke on|off`, `status`, `requests`, `help` or `quit`.

| Condition | What the mock does | What the app shows |
|---|---|---|
| `normal` | Serves the typical fixtures with ETags, heartbeats and ticks | Live |
| `notReady` | Overview without an ETag; alerts, estate and timeline answer 503 `NOT_READY` | Server starting |
| `silent` | Stream sends headers and then nothing; heartbeats and ticks pause | Stale (once data has arrived) |
| `unreachable` | Closes the listener and every connection; connections are refused | Unreachable |
| `unhealthy` | Views and history answer 503 with a bundle error; the session is still served | Server unhealthy, with the server's reason |
| `incompatible.serverTooOld` | Serves a session from a server too old for this app, and ends open streams | Incompatible: update the server |
| `incompatible.clientTooOld` | Serves a session that requires a newer app, and ends open streams | Incompatible: update the app |
| `displaceStream` | One-shot: ends every open stream cleanly, then behaves as `normal` | Stays live and reconnects after the server's retry floor |
| `nonPulse` | Answers every route with an HTML sign-in page | Server unhealthy (not a Pulse server) |

A certificate-untrusted state cannot come from the mock (it has no TLS); use the state override below.

To point the app at the mock, either:

- in Xcode, open Product > Scheme > Edit Scheme > Run > Arguments and tick the disabled
  `-PulseDebugMockServer http://127.0.0.1:8787` entry. Untick it before you commit, and check that
  `git diff apps/ios/Pulse.xcodeproj` shows nothing;
- or launch the installed Debug build with
  `xcrun simctl launch booted com.example.pulse -PulseDebugMockServer http://127.0.0.1:8787`,
  using your `PULSE_BUNDLE_ID` if you set one.

### Phone writes in the mock

`--writes MODE` sets the mock's write path, and `writes MODE` at the prompt changes it while it runs:

| Mode | What the mock does |
|---|---|
| `unsupported` | The default. The write routes answer 404 and the session reports no writes |
| `available` | Writes are advertised and succeed |
| `denied:<reason>` | Every write is refused with this `details.reason`, for example `denied:write-path-degraded` or `denied:device-unauthorized`, with the status and code the contract gives it |
| `denied:proxy` | Behaves as a proxy that refuses the phone: writes answer 401 with an HTML page |
| `denied:header-dropped` | Behaves as a proxy that drops `X-Pulse-Device`: writes answer 403 `cross-origin` |

`--write-latency MS` (or `latency MS` at the prompt) adds 0–60000 milliseconds before each write response. Writes
need a paired device, so combine them with `--push-capability`.

### Debug launch arguments

They are read only in Debug builds; the Release build does not compile the parser, and `verify` proves it.

| Argument | Value | Effect |
|---|---|---|
| `-PulseDebugMockServer` | `http://127.0.0.1:<port>` | Adds the mock as a server (plain HTTP to loopback is allowed in Debug only). Repeatable; the last one is active |
| `-PulseDebugStateOverride` | `loading`, `loading.serverStarting`, `live`, `stale`, `unreachable`, `certificateNotTrusted`, `serverUnhealthy.bundle`, `serverUnhealthy.api`, `serverUnhealthy.decoding`, `serverUnhealthy.nonPulse`, `incompatible.updateApp`, `incompatible.updateServer` | Pins the active server's connection state |
| `-PulseStubScanner` | Any payload | Replaces the camera with a stub scanner that "scans" this payload. Repeatable, delivered in order |
| `-PulseStubCameraPermission` | `notDetermined`, `authorized`, `denied`, `restricted`, `unavailable` | The camera permission the stub scanner reports (default `authorized`) |
| `-PulseResetState` | none | Removes every saved server before the first load |
| `-PulseDebugTimelinePausedOffset` | seconds | Seeds each new monitoring session's Timeline as paused this far in the past, so the out-of-history state can be reached without waiting |
| `-PulseStubAPNsToken` | lowercase hex, 64–200 characters (tests use 64 zeros) | The app receives this as its APNs device token instead of asking Apple. Without it an unsigned build gets no token |
| `-PulseStubNotificationPermission` | `notDetermined`, `granted`, `denied`, `alertsOff`, `timeSensitiveOff` | The notification permission the app reads; asking grants unless `denied`. Delivery, badge and Notification Center stay real |
| `-PulseDebugInjectNotification` | a `push-payload` fixture scenario, e.g. `firing-critical` | After start, posts that fixture as a local notification (collapse id as identifier). Repeatable, in order. Needs `PULSE_CONTRACT_DIR` in the app's environment |
| `-PulseDebugBGRefreshNow` | none | Runs the background registration refresh once after start |
| `-PulseDebugStickyArguments` | none | Keeps this launch's debug arguments (except reset, inject and BG refresh) for the next launch that has none, such as a launch from tapping a notification |
| `-PulseDebugSeedPushStatus` | a notification status key, 1–32 letters, e.g. `refreshOverdue` | Writes the push records for that status for the first saved server before notifications start, so Settings > Notifications shows it without a live flow. An unknown key writes nothing |
| `-PulseDebugDelayNotificationsStart` | milliseconds, 1–60000 | Delays the end of notification start-up by that long, before the app reports ready, so tests can tap a notification or open a pair link before the app is ready |
| `-PulseDebugWrites` | `available`, `denied:<reason>` or `latency:<ms>` | Sets the write path of every `-PulseDebugMockServer` mock before it is added (the mock needs `--control`). `<reason>` is what the session reports: `device-unrecognised`, `auth-mode-none`, `no-trusted-identity`, `push-inactive`, `write-path-degraded`, `capability-false` or `credential-not-received`. Repeatable: the last valid availability and the last valid latency both apply |
| `-PulseDebugInjectAction` | `<fixture> <action> [text]`, where `<action>` is `PULSE_ACK`, `PULSE_SILENCE_1H`, `PULSE_SILENCE_4H` or `PULSE_SILENCE_24H` | After start, posts that `push-payload` fixture and performs the action on it through the real notification-response path. `text` is the typed reply. The last valid one wins. Needs `PULSE_CONTRACT_DIR` in the app's environment |
| `-PulseDebugWidgetGallery` | none | Shows the widget gallery instead of the app |
| `-PulseDebugLiveActivityUpdate` | a `push-live-activity` fixture scenario, e.g. `update-acknowledged` | After start, applies that payload to every followed Live Activity, as a push would. The last valid one wins. Needs `PULSE_CONTRACT_DIR` in the app's environment |

`pulse://debug/notify?scenario=<fixture>` (Debug only) posts that push-payload fixture into the running app, the same
way as `-PulseDebugInjectNotification`. A Release build treats it as an unknown link.

`pulse://debug/live-activity?scenario=<fixture>` (Debug only) applies that `push-live-activity` fixture to the followed
Live Activities of the running app, the same way as `-PulseDebugLiveActivityUpdate`. The fixtures' stale dates have
long passed, so the content shows as stale; add `&current=1` to apply it as if just pushed. A Release build treats it
as an unknown link.

`pulse://debug/pair?server=<index>&pair=<token>` (Debug only) hands a pairing token for the saved server at `<index>`
(in saved order) to the pairing flow, as if a connect link with `pair=` had been confirmed for it. It exists because a
connect link cannot name a loopback, plain-HTTP mock: link validation is the same in Debug and Release. A Release build
treats it as an unknown link.

## Deep links

Pulse opens `pulse://open/<path>?<params>` links. Add `server=<server-id>` to name a saved server. A link for another
server asks before switching, unless you raised it inside the app or tapped a Pulse widget, control or Live Activity
for a saved server (those links carry `via=glance`). A malformed link shows "Couldn't open link" and lands on Overview. Values are percent-encoded. Facet lists are comma-separated. Keys the app does not use are
ignored.

| Path | Parameters | Opens |
|---|---|---|
| `alert` | `fp`: 16 lowercase hex characters (required) | Alert detail over Alerts |
| `target` | `kind`: `host` or `service`; `id`: the drilldown id, 1–512 bytes (both required) | Target detail over Estate |
| `alerts` | `tab`: `firing` (default), `catalog`, `silences`; `sev`, `state`, `group`, `hs`, `family`, `ack` (`acked`, `unacked`): comma lists; `target`: a drilldown id | The Alerts tab with exactly these filters |
| `estate` | `tab`: `inventory` (default), `coverage`, `findings` | The Estate tab |
| `timeline` | `range`: `1h`, `6h`, `24h` (default), `7d`; `sel`: a lane ref such as `host:web01` | The Timeline, live, with that lane highlighted |
| `home` | none | Overview |
| `settings` | none | Settings |
| `onboarding` | none | Settings with the add-server flow open. Ignored while onboarding is already showing |

Examples:

    pulse://open/alert?fp=0123456789abcdef
    pulse://open/target?kind=service&id=svc:web01/nginx
    pulse://open/alerts?tab=firing&sev=critical,warning&hs=host:web01
    pulse://open/timeline?range=6h&sel=host:web01&server=<server-id>

An alert or target that no longer exists opens its "no longer active" or "not in the current estate" state. A list
link replaces that tab's filters, so a link with no filters clears them.

A list link for another server keeps its tab, filters, range and selection for 10 seconds while you confirm the
switch. If you confirm later than that, Pulse opens the section without them. If you decline and then switch to that
server yourself within 10 seconds, the link's filters still apply.

## Notifications

Pulse can receive alert notifications from one saved server, the push server. Pair it by scanning a connect link
that carries a `pair` token, created from **Connect a phone** in the web UI or with `pulse push pair`. Settings >
Notifications shows the status, and the server-side setup is in `docs/runbooks/push.md`.

### Mock

`pulse-mock --push-capability` advertises the push capability and serves the push routes (without it they answer
405). `--scenario OP=NAME` selects a refusal for `pairing-redeem`, `device-register` or `device-remove`, using the
fixture names under `contract/fixtures/push-pairing/` and `contract/fixtures/push-device/` (for example
`--scenario pairing-redeem=rate-limited` or `--scenario device-register=unauthorized`). `--revoked` starts with the
device revoked. At the prompt, `push on|off` and `revoke on|off` flip the capability and the revoke switch.

### Simulating a push

```sh
apps/ios/scripts/simulate-push firing-critical
```

This sends the `contract/fixtures/push-payload/<scenario>.json` fixture to the booted simulator through its
remote-notification path (`xcrun simctl push`), using `PULSE_BUNDLE_ID` from the build settings. It is manual only;
`verify` never calls it. If nothing arrives on an unsigned build, build with the `PULSE_CODE_SIGN_ENTITLEMENTS`
opt-in above. UI tests use `-PulseDebugInjectNotification` and the debug notify link instead, because a test cannot
run `simctl`.

### Manual round trip on a real device

Optional and never run in CI:

- [ ] `Config/Local.xcconfig` sets `PULSE_DEVELOPMENT_TEAM`, `PULSE_BUNDLE_ID` and
      `PULSE_CODE_SIGN_ENTITLEMENTS = Config/Pulse.entitlements`; the team has the Push Notifications capability.
- [ ] The Pulse server has push configured for the same bundle id and the APNs **sandbox** environment (a Debug build
      registers as sandbox).
- [ ] Build and run the Debug app on the iPhone; save the server.
- [ ] Create a pairing link in the web UI (or with `pulse push pair`) and scan it. Allow notifications. Settings >
      Notifications shows "On for {server}", and the server's device list shows the device with its token suffix.
- [ ] Run `pulse push test`. A test notification arrives; tapping it opens the Overview.
- [ ] Fire a test alert in Alertmanager. A firing notification arrives with the expected interruption level
      (critical → Time Sensitive) and the app badge equals the number of firing alerts.
- [ ] Resolve the alert. The resolved notification replaces the firing one in Notification Center and the badge
      decreases (or clears).
- [ ] Lock the phone, fire again, and tap the notification from the Lock Screen with the app terminated. The alert
      detail opens (or the payload-only sheet labelled "Server unreachable" when off the private network).
- [ ] Settings > Notifications > Turn off notifications. The device disappears from the server's device list and the
      badge clears.

## Live Activities

Following an alert from its detail screen starts a Live Activity, which the push server keeps up to date for at most
8 hours. When no more updates are expected or none has arrived in time, it says "No longer updating" and shows the
last known state. A stale activity does not offer **Acknowledge**.

## Screenshots

```sh
apps/ios/scripts/screenshots
```

Runs the `Screenshots` test plan on each device (default `iPhone 17e` and `iPhone 18 Pro Max`, runtime 27.0) in light
and dark at the default and the largest accessibility (AX5) text size, and exports the images to
`screenshots/ios/<device>/<appearance>-<size>/<screen>.png`. `PULSE_IOS_SCREENSHOT_DEVICES` (semicolon-separated)
and `PULSE_IOS_SCREENSHOT_OS` change the set. The set is for human review: it is not a gate and is never committed
(`screenshots/` is gitignored). A full run over both devices takes a couple of hours; set
`PULSE_IOS_SCREENSHOT_DEVICES` to one device for a faster pass.

## Performance plan

The `Performance` test plan runs `MonitoringScrollPerformanceTests` only. It measures the scroll hitch time ratio
(`XCTOSSignpostMetric.scrollDecelerationMetric`, five iterations of a fast swipe) on every monitoring list at its
contract cap: Alerts Firing, the Overview grid, Estate Inventory, declared versus scraped, Findings, and the Timeline
lanes with the `max-size-lanes` and `max-size-intervals` alert histories. The app talks to the in-process mock, which
serves the `max-size` scenarios.

- **Where to run it**: on a real device, the oldest iPhone that runs the deployment target, before each release
  (the release checklist in `docs/runbooks/ios-testflight.md`). In Xcode select the `Pulse` scheme, the
  `Performance` test plan and the device, then Product > Test.
- **Configuration**: Debug, with code coverage off. A test plan cannot choose the build configuration, so Debug comes
  from the scheme's Test action, which stays on Debug; the plan turns coverage off. Debug is required because the
  mock and the debug launch arguments exist only in Debug builds, and a Release build only connects over HTTPS, so
  it cannot reach the plain-HTTP loopback mock.
- **Threshold**: 5 ms/s or less. After the first run on the device, open each case's result in the test report,
  choose Set Baseline, and edit the average to 5.0 ms/s (max STDDEV left at its default). Later runs fail a case
  whose hitch ratio exceeds that baseline.
- **Baselines are not committed**: Xcode stores them under `Pulse.xcodeproj/xcshareddata/xcbaselines/`, keyed by a
  per-machine destination id, so they would not apply on another machine or device. Keep that folder out of
  commits (`git status` must not list it).
- **Simulator numbers are not representative**: the plan builds and runs on a simulator, but its hitch ratios say
  nothing about a device. `apps/ios/scripts/verify` never runs this plan, the Verify plan skips the class, and CI
  does not gate on it.

```sh
xcodebuild test -project apps/ios/Pulse.xcodeproj -scheme Pulse -testPlan Performance \
  -destination 'platform=iOS,name=<device name>' -collect-test-diagnostics never
```

## Status colours

Status is always a **tone** (`ok`, `warn`, `danger`, `info`, `pending`, `neutral`), shown with an icon and text,
never by colour alone. Views use `Tone` accessors (`Tone.ok.foreground` and so on) and never write colour literals;
`ToneUsageTests` enforces that.

The colours live in `Packages/PulseApp/Sources/StatusUI/Resources/Tone.xcassets` as `Tone/<tone>/{fg,bg,border}`,
each with an Any (light) and a Dark appearance, in Display P3. They are converted by hand from the web UI's
`--status-<tone>-{fg,bg,border}` tokens in `apps/web/src/client/styles/theme.css` (`:root` for light, `.dark` for
dark):

1. OKLCh to OKLab: `a = C·cos(h)`, `b = C·sin(h)`, with h in degrees.
2. OKLab to LMS: `l′ = L + 0.3963377774a + 0.2158037573b`, `m′ = L − 0.1055613458a − 0.0638541728b`,
   `s′ = L − 0.0894841775a − 1.2914855480b`, then `l = l′³`, `m = m′³`, `s = s′³`.
3. LMS to linear Display P3 (via linear sRGB and XYZ D65): `P3r = 3.127769l − 2.257136m + 0.129367s`,
   `P3g = −1.091009l + 2.413331m − 0.322322s`, `P3b = −0.026010l − 0.508042m + 1.534052s`.
4. Gamma (the sRGB transfer function, shared by Display P3): `12.92v` for `v ≤ 0.0031308`, otherwise
   `1.055·v^(1/2.4) − 0.055`.
5. Clip each component to [0, 1] and round to 3 decimals. † marks a clipped component, with its unclipped value.
   Clipping matches what browsers render; the excursions are at most 0.020.

Achromatic tokens (`C = 0`) convert exactly to `r = g = b = gamma(L³)`.

| Tone | Role | Light oklch (`:root`) | Light P3 (r, g, b) | Dark oklch (`.dark`) | Dark P3 (r, g, b) |
|---|---|---|---|---|---|
| ok | fg | `0.5 0.13 150` | 0.215, 0.459, 0.247 | `0.76 0.15 150` | 0.489, 0.788, 0.517 |
| ok | bg | `0.96 0.04 150` | 0.897, 0.977, 0.900 | `0.26 0.05 150` | 0.089, 0.165, 0.096 |
| ok | border | `0.8 0.1 150` | 0.614, 0.810, 0.627 | `0.42 0.08 150` | 0.208, 0.345, 0.221 |
| warn | fg | `0.52 0.11 70` | 0.537, 0.369, 0.126 | `0.8 0.13 80` | 0.883, 0.713, 0.386 |
| warn | bg | `0.97 0.05 85` | 1.000†, 0.957, 0.829 (r 1.011) | `0.27 0.05 75` | 0.195, 0.138, 0.044 |
| warn | border | `0.82 0.11 80` | 0.888, 0.745, 0.475 | `0.45 0.08 75` | 0.416, 0.312, 0.142 |
| danger | fg | `0.52 0.19 27` | 0.685, 0.201, 0.173 | `0.72 0.17 25` | 0.926, 0.483, 0.446 |
| danger | bg | `0.96 0.03 20` | 1.000†, 0.923, 0.918 (r 1.008) | `0.26 0.06 25` | 0.218, 0.097, 0.087 |
| danger | border | `0.8 0.09 22` | 0.907, 0.667, 0.650 | `0.44 0.1 25` | 0.470, 0.240, 0.220 |
| info | fg | `0.5 0.15 255` | 0.185, 0.379, 0.690 | `0.73 0.12 250` | 0.476, 0.671, 0.920 |
| info | bg | `0.96 0.03 250` | 0.903, 0.955, 1.000† (b 1.020) | `0.26 0.05 250` | 0.081, 0.144, 0.225 |
| info | border | `0.8 0.08 250` | 0.626, 0.757, 0.925 | `0.44 0.08 250` | 0.215, 0.330, 0.477 |
| pending | fg | `0.5 0.17 300` | 0.429, 0.276, 0.681 | `0.74 0.13 300` | 0.699, 0.597, 0.920 |
| pending | bg | `0.96 0.03 300` | 0.954, 0.933, 1.000† (b 1.011) | `0.26 0.05 300` | 0.150, 0.119, 0.215 |
| pending | border | `0.8 0.08 300` | 0.761, 0.703, 0.903 | `0.44 0.08 300` | 0.340, 0.284, 0.458 |
| neutral | fg | `0.47 0 0` | 0.356, 0.356, 0.356 | `0.72 0 0` | 0.645, 0.645, 0.645 |
| neutral | bg | `0.955 0 0` | 0.941, 0.941, 0.941 | `0.26 0 0` | 0.141, 0.141, 0.141 |
| neutral | border | `0.85 0 0` | 0.806, 0.806, 0.806 | `0.4 0 0` | 0.281, 0.281, 0.281 |

The conversion is not automated. When `theme.css` changes a status token, update by hand: this table, the colour set
in `Tone.xcassets`, and the expected value in `ToneAssetTests`. Nothing on Linux CI notices a colour-only web change.

Which tone, label, icon and variant each target status, alert severity and alert state uses is pinned to the web
tables instead. `Packages/PulseApp/Sources/StatusUI/Resources/web-status-tables.json` is generated from the web's
status maps; regenerate it with `bun run ios:status-tables` after a web status-map change (`bun test` fails while it
is stale), and `StatusTableParityTests` checks the Swift `StatusTables` against it.

## Regenerating the parity file

The monitoring logic and copy are pinned to the web's own models through two generated files:

- `Packages/PulseKit/Tests/MonitoringCoreTests/Resources/web-monitoring-parity.json`: ordering, filtering,
  status and formatting cases the MonitoringCore port is tested against.
- `Packages/PulseApp/Tests/MonitoringTests/Resources/web-monitoring-copy.json`: the web copy, VoiceOver labels and
  preference limits the Monitoring screens must reproduce.

Both are produced from the web modules and the contract fixtures by one generator. After a change to a pinned web
model or to `contract/` fixtures, run it from the repository root and commit both JSON files:

```bash
bun run ios:monitoring-parity           # write both files
bun run ios:monitoring-parity --check   # exit 1 when either committed file is stale
```

`bun test` fails while either file is stale. Never edit them by hand.

## Why bash, not bun

The rest of the repository writes its scripts in bun TypeScript. `verify`, `screenshots` and `lib.sh` are bash on
purpose: they orchestrate `xcodebuild`, `swift` and `simctl`, they must run on a Mac that has never run
`bun install`, and `apps/ios` stays outside the bun workspaces (it has no `package.json`). They target macOS's
`/bin/bash` 3.2, so they avoid associative arrays, `mapfile` and other bash 4 features. bun is only a launcher for
`bun run verify:ios` and the optional lint stage.

## Autonomous loop

The rauf loop's verify command is project-wide: `profile.verify` in the gitignored `.rauf.json` at the repository
root, normally `bun test && bun run smoke && bun run typecheck`. Before running an `ios-*` backlog, swap it to the iOS
gate, and restore it afterwards. From the repository root:

```sh
# swap
jq -r '.profile.verify' .rauf.json > .rauf/verify.prev
jq '.profile.verify = "bun run verify:ios"' .rauf.json > .rauf/rauf.json.tmp && mv .rauf/rauf.json.tmp .rauf.json
jq -r '.profile.verify' .rauf.json        # prints: bun run verify:ios

# restore, after the ios-* backlog
jq --arg v "$(cat .rauf/verify.prev)" '.profile.verify = $v' .rauf.json > .rauf/rauf.json.tmp \
  && mv .rauf/rauf.json.tmp .rauf.json && rm .rauf/verify.prev
jq -r '.profile.verify' .rauf.json        # prints the bun gate again
```

`.rauf/` is gitignored, so neither file can be committed. A full `verify` takes several minutes (around 15 with the
UI suites), so the loop's iteration timeout must allow for it, and an iteration runs it in the foreground. The same
commands are in the runbook `docs/runbooks/ios-testflight.md`, section "Developing". Every `ios-*` backlog item that
touches `apps/ios` carries the acceptance criterion "`bun run verify:ios` exits 0 (full run; not `--quick`)."

## Releasing

Signed archives, export and the TestFlight upload are covered step by step in the runbook
`docs/runbooks/ios-testflight.md`. It needs a `Config/Local.xcconfig` with your own team id and bundle id; nothing
about releasing is committed.

## Public-safe

Everything tracked under `apps/ios` uses only the placeholders in `CONTRIBUTING.md` "Public-safe placeholders":
`example.com` hosts, loopback addresses and the team id `ABCDE12345`. Build output stays under relative paths
(`.build/`), and `xcuserdata/` and `Config/Local.xcconfig` are gitignored. Run `bun run lint:public-safe` before
committing; `verify` stage 6 runs it over the tracked files.
