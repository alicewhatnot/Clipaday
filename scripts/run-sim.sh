#!/usr/bin/env bash
# Builds the app, then installs and launches it on a simulator or a connected iPhone.
# A simulator is booted first if needed. Prints only errors and a one-line success message.
#
# Usage: scripts/run-sim.sh ["Device name"]   (default: iPhone 18 Pro)
#   scripts/run-sim.sh                 iPhone 18 Pro simulator
#   scripts/run-sim.sh "iPhone 17e"    another simulator, by exact name
#   scripts/run-sim.sh Viridis         a physical iPhone, by its name in Finder/Xcode

set -euo pipefail

DEVICE_NAME="${1:-iPhone 18 Pro}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEME="EveryFrame"
# Kept outside the repo: ~/Documents may be synced by iCloud Drive, which adds extended
# attributes that make code signing fail ("resource fork ... detritus not allowed").
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/$SCHEME-run-sim"
LOG="$(mktemp -t run-sim)"
trap 'rm -f "$LOG"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

# MARK: - Find the device

# Simulators are checked first. Exact name match, so "iPhone 18 Pro" doesn't also
# pick "iPhone 18 Pro Max".
UDID="$(xcrun simctl list devices available \
    | grep -F "    $DEVICE_NAME (" \
    | head -n 1 \
    | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' || true)"

if [[ -n "$UDID" ]]; then
    KIND="simulator"
    PRODUCTS="Debug-iphonesimulator"
else
    # devicectl's table starts each row with the device name; match the whole name.
    DEVICE_ROW="$(xcrun devicectl list devices 2>/dev/null \
        | grep -E "^$(printf '%s' "$DEVICE_NAME" | sed 's/[][\.*^$/]/\\&/g') {2,}" \
        | grep -F "physical" | head -n 1 || true)"
    if [[ -z "$DEVICE_ROW" ]]; then
        {
            echo "error: no simulator or iPhone named \"$DEVICE_NAME\"."
            echo "Simulators:"
            xcrun simctl list devices available | grep -E '^\s+iPhone' | sed -E 's/ \([0-9A-F-]{36}\).*//'
            echo "Physical devices:"
            xcrun devicectl list devices 2>/dev/null | grep -F physical | awk '{print "    " $1}'
        } >&2
        exit 1
    fi
    if ! grep -qE '\b(connected|available)\b' <<<"$DEVICE_ROW" || grep -q 'unavailable' <<<"$DEVICE_ROW"; then
        fail "$DEVICE_NAME isn't reachable. Connect it by cable or put it on the same Wi-Fi, and unlock it."
    fi
    UDID="$(grep -oE '[0-9A-F]{8}-[0-9A-F]{16}' <<<"$DEVICE_ROW" | head -n 1)"
    [[ -n "$UDID" ]] || fail "couldn't read the UDID for $DEVICE_NAME"
    KIND="device"
    PRODUCTS="Debug-iphoneos"
fi

APP_PATH="$DERIVED_DATA/Build/Products/$PRODUCTS/$SCHEME.app"

# MARK: - Build

if [[ "$KIND" == "simulator" ]]; then
    # Start booting first so it overlaps with the build.
    if ! xcrun simctl list devices | grep -F "$UDID" | grep -q "(Booted)"; then
        xcrun simctl boot "$UDID" >"$LOG" 2>&1 || fail "couldn't boot $DEVICE_NAME: $(cat "$LOG")"
    fi
    open -a Simulator --args -CurrentDeviceUDID "$UDID" >/dev/null 2>&1 || true
    SIGNING_ARGS=()
else
    # Lets Xcode create or refresh the development profile for this phone.
    SIGNING_ARGS=(-allowProvisioningUpdates)
fi

if ! xcodebuild \
    -project "$ROOT/$SCHEME.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration Debug \
    -destination "id=$UDID" \
    -derivedDataPath "$DERIVED_DATA" \
    ${SIGNING_ARGS[@]+"${SIGNING_ARGS[@]}"} \
    build >"$LOG" 2>&1; then
    # Compiler errors if there are any, otherwise the failing step (e.g. signing or scheme problems).
    if grep -qE '^[^[:space:]].*error: ' "$LOG"; then
        grep -E '^[^[:space:]].*error: ' "$LOG" | sort -u >&2
    elif grep -q 'The following build commands failed' "$LOG"; then
        sed -n '/The following build commands failed/,$p' "$LOG" >&2
    else
        tail -n 20 "$LOG" >&2
    fi
    fail "build failed"
fi

[[ -d "$APP_PATH" ]] || fail "built app not found at $APP_PATH"
BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$APP_PATH/Info.plist")"

# MARK: - Install and launch

if [[ "$KIND" == "simulator" ]]; then
    xcrun simctl bootstatus "$UDID" -b >"$LOG" 2>&1 || fail "$DEVICE_NAME didn't finish booting: $(tail -n 5 "$LOG")"
    xcrun simctl install "$UDID" "$APP_PATH" >"$LOG" 2>&1 || fail "install failed: $(cat "$LOG")"
    xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE_ID" >"$LOG" 2>&1 \
        || fail "launch failed: $(cat "$LOG")"
    echo "Launched $SCHEME on the $DEVICE_NAME simulator."
else
    xcrun devicectl device install app --device "$UDID" "$APP_PATH" >"$LOG" 2>&1 \
        || fail "install on $DEVICE_NAME failed: $(grep -iE 'error|reason' "$LOG" | head -n 5)"
    if ! xcrun devicectl device process launch --device "$UDID" --terminate-existing "$BUNDLE_ID" >"$LOG" 2>&1; then
        if grep -qi 'locked' "$LOG"; then
            fail "installed, but $DEVICE_NAME is locked. Unlock it and run again, or open the app on the phone."
        fi
        fail "installed, but launch on $DEVICE_NAME failed: $(grep -iE 'error|reason' "$LOG" | head -n 5)"
    fi
    echo "Launched $SCHEME on $DEVICE_NAME."
fi
