# apps/ios/scripts/lib.sh — shared by verify and screenshots. Sourced, not run.
# Bash 3.2 compatible (macOS /bin/bash): no associative arrays, no mapfile, no ${x,,}; empty arrays are
# expanded as ${a[@]+"${a[@]}"} so `set -u` does not trip on them.

# ── Pins. Bump all four together with each Xcode major, in the change that raises
#    IPHONEOS_DEPLOYMENT_TARGET (Config/Base.xcconfig), and update ios.yml's runner image and xcode-select path. ──
PULSE_IOS_MIN_XCODE_MAJOR=27
PULSE_IOS_PINNED_OS="27.0"
PULSE_IOS_DEFAULT_DESTINATION="platform=iOS Simulator,name=iPhone 17,OS=${PULSE_IOS_PINNED_OS}"
PULSE_MIN_MACOS_MAJOR=26
PULSE_BUN_VERSION="1.3.9"   # mirrors .github/workflows/ci.yml and ios.yml

# ── Locations. Everything below apps/ios is passed to tools relative to apps/ios, so no absolute path is printed. ──
PULSE_IOS_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PULSE_REPO_ROOT="$(cd "$PULSE_IOS_ROOT/../.." && pwd)"
PULSE_DERIVED_DATA=".build/DerivedData"
PULSE_RESULTS=".build/results"
PULSE_SCRIPT_NAME="${PULSE_SCRIPT_NAME:-ios}"

# ── Output. ──
pulse_info()   { printf '    %s\n' "$*"; }
pulse_warn()   { printf '%s: warning: %s\n' "$PULSE_SCRIPT_NAME" "$*" >&2; }
pulse_banner() { printf '\n==> [%s] %s\n' "$1" "$2"; }
# pulse_die CODE MESSAGE... — print to stderr and exit with CODE (1 = change defect, 2 = environment).
pulse_die() {
  local code="$1"
  shift
  printf '%s: error: %s\n' "$PULSE_SCRIPT_NAME" "$*" >&2
  exit "$code"
}

# ── Environment checks (all exit 2). ──
pulse_require_macos() {
  if [ "$(uname -s)" != Darwin ]; then
    pulse_die 2 "the iOS tree builds on macOS only (Xcode). Linux CI covers apps/ios through bun test's public-safe lint."
  fi
  local v major
  v="$(sw_vers -productVersion)"
  major="${v%%.*}"
  if [ "$major" -lt "$PULSE_MIN_MACOS_MAJOR" ]; then
    pulse_die 2 "macOS $v is too old: Xcode $PULSE_IOS_MIN_XCODE_MAJOR and the PulseKit host tests need macOS $PULSE_MIN_MACOS_MAJOR or later."
  fi
}

# Sets PULSE_XCODE_VERSION. Fails when xcodebuild is missing, points at the Command Line Tools only, or is < 27.
pulse_require_xcode() {
  if ! command -v xcodebuild >/dev/null 2>&1; then
    pulse_die 2 "xcodebuild not found. Install Xcode $PULSE_IOS_MIN_XCODE_MAJOR, then: sudo xcode-select -s <Xcode>/Contents/Developer"
  fi
  local out ver major
  if ! out="$(xcodebuild -version 2>&1)"; then
    pulse_die 2 "xcodebuild -version failed (is xcode-select pointing at the Command Line Tools?): $out
  Fix: sudo xcode-select -s <Xcode $PULSE_IOS_MIN_XCODE_MAJOR>/Contents/Developer"
  fi
  ver="$(printf '%s\n' "$out" | awk '/^Xcode /{ print $2; exit }')"
  major="${ver%%.*}"
  case "$major" in
    '' | *[!0-9]*) pulse_die 2 "could not read the Xcode version from: $out" ;;
  esac
  if [ "$major" -lt "$PULSE_IOS_MIN_XCODE_MAJOR" ]; then
    pulse_die 2 "Xcode $ver is selected; Xcode $PULSE_IOS_MIN_XCODE_MAJOR or later is required (iOS $PULSE_IOS_PINNED_OS SDK).
  Fix: sudo xcode-select -s <Xcode $PULSE_IOS_MIN_XCODE_MAJOR>/Contents/Developer"
  fi
  PULSE_XCODE_VERSION="$ver"
}

# pulse_simulator_udid NAME OS < "$(xcrun simctl list devices available)"
# Prints the UDID of the first available device named exactly NAME on runtime "iOS OS" (OS may be "latest",
# meaning any iOS runtime), or nothing. "iPhone 17" does not match "iPhone 17 Pro".
pulse_simulator_udid() {
  awk -v name="$1" -v os="$2" '
    /^-- / { runtime = $0; sub(/^-- /, "", runtime); sub(/ --$/, "", runtime); next }
    {
      line = $0; sub(/^[ \t]+/, "", line)
      if (index(line, name " (") != 1) next
      if (os == "latest") { if (runtime !~ /^iOS /) next }
      else if (runtime != "iOS " os) next
      udid = substr(line, length(name) + 3); sub(/\).*/, "", udid)
      print udid; exit
    }'
}

# Resolves the destination for stages 3 and 4. Sets PULSE_DEST and PULSE_DEST_UDID, or exits 2 with a readable message.
pulse_resolve_destination() {
  PULSE_DEST="${PULSE_IOS_DESTINATION:-$PULSE_IOS_DEFAULT_DESTINATION}"
  local platform="" name="" os="" id="" rest="$PULSE_DEST," field devices
  while [ -n "$rest" ]; do
    field="${rest%%,*}"
    rest="${rest#*,}"
    case "$field" in
      platform=*) platform="${field#platform=}" ;;
      name=*) name="${field#name=}" ;;
      OS=*) os="${field#OS=}" ;;
      id=*) id="${field#id=}" ;;
      '') ;;
      *) pulse_die 2 "unsupported destination field '$field' in: $PULSE_DEST" ;;
    esac
  done
  if [ -n "$platform" ] && [ "$platform" != "iOS Simulator" ]; then
    pulse_die 2 "the destination must be an iOS Simulator (platform=iOS Simulator,…); got: $PULSE_DEST"
  fi
  if ! devices="$(xcrun simctl list devices available 2>&1)"; then
    pulse_die 2 "xcrun simctl list devices available failed: $devices"
  fi
  if [ -n "$id" ]; then
    if ! printf '%s\n' "$devices" | grep -qF "($id)"; then
      pulse_die 2 "no available simulator with id $id (xcrun simctl list devices available)."
    fi
    PULSE_DEST_UDID="$id"
    return 0
  fi
  if [ -z "$name" ]; then
    pulse_die 2 "the destination must name a device (name=…) or a simulator id (id=…); got: $PULSE_DEST"
  fi
  PULSE_DEST_UDID="$(pulse_simulator_udid "$name" "${os:-latest}" <<<"$devices")"
  if [ -z "$PULSE_DEST_UDID" ]; then
    local have
    have="$(printf '%s\n' "$devices" | grep -E '^[[:space:]]+iPhone' | sed -E 's/^[[:space:]]+//; s/ \(.*//' | sort -u | tr '\n' ',' | sed 's/,$//; s/,/, /g')"
    pulse_die 2 "simulator destination not available: $PULSE_DEST
  No available \"$name\" device on runtime \"iOS ${os:-any}\" (xcrun simctl list devices available).
  Available iPhone devices: ${have:-none}
  Fix one of:
    - install the iOS ${os:-$PULSE_IOS_PINNED_OS} simulator runtime (Xcode > Settings > Components), then
      xcrun simctl create \"$name\" \"$name\" com.apple.CoreSimulator.SimRuntime.iOS-$(printf '%s' "${os:-$PULSE_IOS_PINNED_OS}" | tr . -)
    - or override the pin: PULSE_IOS_DESTINATION='platform=iOS Simulator,name=<device>,OS=<version>'"
  fi
}

# pulse_coverage_percent SOURCE_DIR < "$(xcrun xccov view --report --json X.xcresult)"
# Prints the line coverage of the sources under SOURCE_DIR as "<percent> <covered>/<executable>" (e.g.
# "90.61 7411/8179"), or nothing when no file under SOURCE_DIR is in the report. SOURCE_DIR is matched as a path
# fragment such as "/Packages/PulseKit/Sources/PulseKit/". The libraries are linked statically into each test bundle,
# so a source file appears once per bundle that links it; each file counts once, at its best-covered entry.
pulse_coverage_percent() {
  jq -r --arg dir "$1" '
    [.targets[]?.files[]? | select(.path | contains($dir))]
    | group_by(.path) | map(max_by(.coveredLines))
    | if length == 0 then empty
      else (map(.coveredLines) | add) as $c | (map(.executableLines) | add) as $e
        | if $e > 0 then "\($c) \($e)" else empty end
      end' | awk '{ printf "%.2f %d/%d\n", $1 * 100 / $2, $1, $2 }'
}

# pulse_xcodebuild ACTION [ARGS...] — xcodebuild with the shared project, scheme, DerivedData and
# signing-free settings. Never signs: every caller in this tree is unsigned.
pulse_xcodebuild() {
  local quiet=(-quiet)
  if [ "${PULSE_IOS_VERBOSE:-0}" = 1 ]; then quiet=(); fi
  xcodebuild ${quiet[@]+"${quiet[@]}"} \
    -project Pulse.xcodeproj \
    -scheme Pulse \
    -derivedDataPath "$PULSE_DERIVED_DATA" \
    "$@" \
    CODE_SIGNING_ALLOWED=NO \
    COMPILER_INDEX_STORE_ENABLE=NO
}

# Flags for every `xcodebuild test` / `test-without-building`: one simulator, the pinned one.
PULSE_TEST_FLAGS=(-parallel-testing-enabled NO)

# Lower-case, non-alphanumerics to "-": "iPhone 18 Pro Max" -> "iphone-18-pro-max".
pulse_slug() { printf '%s' "$1" | tr '[:upper:]' '[:lower:]' | tr -c 'a-z0-9' '-'; }
