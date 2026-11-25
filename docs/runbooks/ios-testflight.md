---
title: iOS TestFlight
description: Build the Pulse iPhone app under your own Apple team, archive it, and upload it to TestFlight; require the ios CI check; and point the autonomous loop at the iOS verify command while developing.
slug: ios-testflight
---

# iOS TestFlight

This runbook takes the Pulse iPhone app from a clone of this repository to a build in TestFlight under **your own**
Apple team. Nothing here is shared: there is no common team, bundle identifier or relay, and nothing you enter is
committed. It runs on a Mac, unlike the other [runbooks](/runbooks/).

It also covers two maintainer steps: requiring the `ios` CI check, and pointing the autonomous loop at the iOS verify
command while you develop.

## Prerequisites

- A Mac with macOS 26 or later and **Xcode 27** selected (`xcodebuild -version` prints `Xcode 27.…`).
- A clone of this repository. bun 1.3.9 is optional, and only needed for the public-safe lint stage.
- For TestFlight only: a paid **Apple Developer Program** membership. The simulator build and all tests need no Apple
  account.

Placeholders used below: Team ID `ABCDE12345`, bundle identifier `com.example.pulse`. Use your own values, and only
in your local configuration file.

## 1. Create your local configuration

**Command**

```sh
cd apps/ios
cp Config/Local.example.xcconfig Config/Local.xcconfig
# edit Config/Local.xcconfig:
#   PULSE_BUNDLE_ID = <a reverse-DNS id you control, e.g. com.example.pulse>
#   PULSE_DEVELOPMENT_TEAM = <your 10-character Team ID, e.g. ABCDE12345>
```

Your Team ID is in Xcode > Settings > Accounts > (your team) and in your developer account's membership details.

**Verify (content)**

```sh
git check-ignore -v Config/Local.xcconfig      # prints the apps/ios/.gitignore rule; the file is never committed
xcodebuild -showBuildSettings -project Pulse.xcodeproj -scheme Pulse -configuration Release \
  | grep -E ' (DEVELOPMENT_TEAM|PRODUCT_BUNDLE_IDENTIFIER) = '
```

The two settings show **your** values, not the placeholders.

**Rollback**: `rm Config/Local.xcconfig`. The project falls back to the committed placeholder defaults.

## 2. Sign in to Xcode with your Apple account

**Command**: Xcode > Settings > Accounts > + > Apple Account, then sign in with the account that belongs to your team.

**Verify (content)**: the Accounts pane lists your team with role Admin, App Manager or Developer.

**Rollback**: select the account and press -.

## 3. Create the app record

**Command**: in App Store Connect, go to Apps > + > New App. Choose platform iOS, enter a name, and select your
`PULSE_BUNDLE_ID` as the bundle ID. If the bundle ID is not offered yet, register it under Certificates, Identifiers
& Profiles > Identifiers > App IDs. Automatic signing in step 5 can also register it.

**Verify (content)**: the new app's App Information page shows your bundle ID.

**Rollback**: remove the app record (App Information > Remove App). It can be removed only before any build is
reviewed.

## 4. Verify the tree

**Command**

```sh
bun run verify:ios        # or: apps/ios/scripts/verify
```

**Verify (content)**: the summary ends `verify: PASS`, and the lint stage line reads `ok`, not `SKIPPED`.

Read-only, so there is no rollback.

**Release checklist (manual, on a device).** The gate above runs on the simulator. Before each release, also:

- Run the Performance test plan on the oldest supported iPhone; confirm each case's baseline is 5.0 ms/s and every
  case passes; record the hitch ratios in the release notes.

How to run the plan and set the baselines is in `apps/ios/README.md`, section "Performance plan".

## 5. Archive a signed Release build

The supported path is the command line below. Xcode's Product > Archive (scheme Pulse, destination Any iOS Device)
produces the same archive and opens the Organizer for step 6.

**Command**

```sh
cd apps/ios
BUILD_NUMBER="$(date -u +%Y%m%d%H%M)"     # must increase with every upload of the same version
xcodebuild archive \
  -project Pulse.xcodeproj -scheme Pulse -configuration Release \
  -destination generic/platform=iOS \
  -archivePath .build/release/Pulse.xcarchive \
  -derivedDataPath .build/DerivedData \
  -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD_NUMBER"
```

Signing is automatic (`CODE_SIGN_STYLE = Automatic`), with the team and bundle ID from `Config/Local.xcconfig`.
`-allowProvisioningUpdates` lets Xcode create the distribution certificate and profile with your signed-in account.

**Verify (content)**

```sh
plutil -p .build/release/Pulse.xcarchive/Info.plist
```

`ApplicationProperties` shows your `CFBundleIdentifier`, a `Team` equal to your Team ID, a `SigningIdentity`
starting `Apple Distribution` or `Apple Development`, and `CFBundleVersion` equal to `$BUILD_NUMBER`.

**Rollback**: `rm -rf .build/release/Pulse.xcarchive`. Everything under `apps/ios/.build/` is gitignored.

## 6. Export and upload to TestFlight

The supported path is `xcodebuild -exportArchive` with `destination = upload`, which uploads with your Xcode account.
Generate the export options locally. Nothing here is committed.

**Command**

```sh
cd apps/ios
TEAM="$(awk -F' *= *' '$1 == "PULSE_DEVELOPMENT_TEAM" { print $2 }' Config/Local.xcconfig)"
OPTS=.build/release/ExportOptions.plist
plutil -create xml1 "$OPTS"
plutil -insert method -string app-store-connect "$OPTS"
plutil -insert destination -string upload "$OPTS"
plutil -insert teamID -string "$TEAM" "$OPTS"
plutil -insert signingStyle -string automatic "$OPTS"
plutil -insert uploadSymbols -bool YES "$OPTS"
plutil -insert manageAppVersionAndBuildNumber -bool NO "$OPTS"
xcodebuild -exportArchive \
  -archivePath .build/release/Pulse.xcarchive \
  -exportOptionsPlist "$OPTS" \
  -exportPath .build/release/export \
  -allowProvisioningUpdates
```

The resulting `ExportOptions.plist` reads, in XML (team placeholder shown):

```xml
<plist version="1.0">
<dict>
  <key>destination</key><string>upload</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>method</key><string>app-store-connect</string>
  <key>signingStyle</key><string>automatic</string>
  <key>teamID</key><string>ABCDE12345</string>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
```

Alternatives, each producing the same upload:

- Xcode Organizer: Window > Organizer > Archives > Distribute App > TestFlight & App Store.
- Export with `destination = export`, then upload the exported package with Apple's Transporter app.
- For a machine without an Xcode account: `-exportArchive` with an App Store Connect API key
  (`-authenticationKeyPath`, `-authenticationKeyID`, `-authenticationKeyIssuerID`). Keep the key outside the
  repository.

**Verify (content)**

- The command output reports the upload succeeded, with `** EXPORT SUCCEEDED **`.
- In App Store Connect > (your app) > TestFlight, a build `0.1.0 ($BUILD_NUMBER)` appears as Processing, then becomes
  available for testing. The app declares no non-exempt encryption (`ITSAppUsesNonExemptEncryption = false`), so no
  export-compliance question blocks it.

**Rollback**: in TestFlight, open the build and choose Expire Build. A build number cannot be reused, so the next
upload needs a new `$BUILD_NUMBER`.

**Common failures**

| Symptom | Cause | Fix |
|---|---|---|
| "No Accounts" / "No signing certificate" | Step 2 not done, or the account lacks a role | Sign in (step 2) |
| "No suitable application records were found" | No app record for this bundle ID | Step 3 |
| "The bundle version must be higher" | `$BUILD_NUMBER` reused | Re-run step 5 with a new number |
| Bundle ID is the placeholder | `Config/Local.xcconfig` missing or misspelt | Step 1, then re-archive |

## 7. Check a connect link from the system camera (manual)

The automated suite delivers connect links to the app directly. It cannot drive the system Camera app, so check that
path by hand once per TestFlight build, on a real iPhone.

**Command**

1. Install the build from the TestFlight app on an iPhone, open it once, and leave it on the first screen.
2. Show a connect link as a QR code: the QR code on your Pulse server's web connect screen, or any QR code that
   encodes a link such as `pulse://connect?v=1&url=https%3A%2F%2Fpulse.example.com`.
3. Open the system Camera app (not the scanner inside Pulse), point it at the code, and tap the Pulse banner it
   offers.

**Verify (content)**

- Pulse opens and shows a confirmation sheet naming the server address from the link. Nothing is saved until you
  tap Add.
- Cancel leaves the server list unchanged. Repeating with Add saves the server and makes it the active one.
- A link the app refuses (for example one with an `http` address) shows the refusal message, and nothing is saved.

**Rollback**: if you added a test server, remove it in Settings > Servers (swipe the row left, tap Remove, then confirm).

## 8. Require the ios check (repository maintainers, once)

Do this after `.github/workflows/ios.yml` has run at least once on `main`, so the check name is known.

**Command**: Settings > Branches > the `main` protection rule > Require status checks to pass > add `ios`. Do not
add `changes`. With the GitHub CLI, using your own owner and repository:

```sh
gh api --method POST repos/OWNER/REPO/branches/main/protection/required_status_checks/contexts -f 'contexts[]=ios'
```

If the repository uses rulesets, add `ios` to the ruleset's required status checks instead.

**Verify (content)**

```sh
gh api repos/OWNER/REPO/branches/main/protection/required_status_checks --jq .contexts
```

The list includes `"ios"` next to the existing `"ci"`. A PR that changes only web files shows `ios` as Skipped and
stays mergeable. A PR that changes `apps/ios/` cannot merge until `ios` passes.

**Rollback**

```sh
gh api --method DELETE repos/OWNER/REPO/branches/main/protection/required_status_checks/contexts -f 'contexts[]=ios'
```

## Developing

**Run the app against the mock server.** Start the mock in one terminal:

```sh
swift run --package-path apps/ios/Packages/PulseKit pulse-mock --port 8787
```

Then either:

- in Xcode, open Product > Scheme > Edit Scheme > Run > Arguments and tick the disabled
  `-PulseDebugMockServer http://127.0.0.1:8787` entry. Untick it before you commit, and check
  `git diff apps/ios/Pulse.xcodeproj` shows nothing;
- or launch the installed Debug build with
  `xcrun simctl launch booted com.example.pulse -PulseDebugMockServer http://127.0.0.1:8787`,
  using your `PULSE_BUNDLE_ID` if you set one.

The mock allowance exists only in Debug builds. A Release build ignores the argument.

**Verification commands.**

| Command | Use |
|---|---|
| `bun run verify:ios` | The gate: what backlog acceptance criteria, the loop and CI run |
| `apps/ios/scripts/verify --quick` | Fast inner loop without UI tests. Never counts as acceptance |
| `apps/ios/scripts/verify --build-only` | Compile everything and run the plist check |
| `apps/ios/scripts/screenshots` | Review set under `screenshots/ios/`. Not committed, not a gate |

`PULSE_IOS_DESTINATION='platform=iOS Simulator,name=<device>,OS=<version>'` overrides the pinned simulator.

**Point the autonomous loop at the iOS command.** rauf's verify command is project-wide (`profile.verify` in the
gitignored `.rauf.json`). Swap it before running an `ios-*` backlog, and restore it afterwards.

**Command**

```sh
jq -r '.profile.verify' .rauf.json > .rauf/verify.prev
jq '.profile.verify = "bun run verify:ios"' .rauf.json > .rauf/rauf.json.tmp && mv .rauf/rauf.json.tmp .rauf.json
```

**Verify (content)**: `jq -r '.profile.verify' .rauf.json` prints `bun run verify:ios`.

**Rollback (after the ios-* backlog)**

```sh
jq --arg v "$(cat .rauf/verify.prev)" '.profile.verify = $v' .rauf.json > .rauf/rauf.json.tmp \
  && mv .rauf/rauf.json.tmp .rauf.json && rm .rauf/verify.prev
```

`jq -r '.profile.verify' .rauf.json` again prints the bun gate (`bun test && bun run smoke && bun run typecheck`).
`.rauf/` is gitignored, so neither file can be committed. This swap is replaced by a per-backlog override once the
upstream feature-forge proposal (#370) lands.
