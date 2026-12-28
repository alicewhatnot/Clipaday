#!/usr/bin/env bash
# Builds the app, boots an iPhone simulator if needed, then installs and launches it.
# Prints only errors and a one-line success message.
#
# Usage: scripts/run-sim.sh ["Simulator name"]   (default: iPhone 18 Pro)

set -euo pipefail

SIM_NAME="${1:-iPhone 18 Pro}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEME="clipaday"
# Kept outside the repo: ~/Documents may be synced by iCloud Drive, which adds extended
# attributes that make code signing fail ("resource fork ... detritus not allowed").
DERIVED_DATA="$HOME/Library/Developer/Xcode/DerivedData/$SCHEME-run-sim"
APP_PATH="$DERIVED_DATA/Build/Products/Debug-iphonesimulator/$SCHEME.app"
LOG="$(mktemp -t run-sim)"
trap 'rm -f "$LOG"' EXIT

fail() {
    echo "error: $*" >&2
    exit 1
}

# Exact name match, so "iPhone 18 Pro" doesn't also pick "iPhone 18 Pro Max".
UDID="$(xcrun simctl list devices available \
    | grep -F "    $SIM_NAME (" \
    | head -n 1 \
    | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' || true)"

if [[ -z "$UDID" ]]; then
    echo "error: no available simulator named \"$SIM_NAME\". Available iPhones:" >&2
    xcrun simctl list devices available | grep -E '^\s+iPhone' | sed -E 's/ \([0-9A-F-]{36}\).*//' >&2
    exit 1
fi

# Start booting first so it overlaps with the build.
if ! xcrun simctl list devices | grep -F "$UDID" | grep -q "(Booted)"; then
    xcrun simctl boot "$UDID" >"$LOG" 2>&1 || fail "couldn't boot $SIM_NAME: $(cat "$LOG")"
fi
open -a Simulator --args -CurrentDeviceUDID "$UDID" >/dev/null 2>&1 || true

if ! xcodebuild \
    -project "$ROOT/$SCHEME.xcodeproj" \
    -scheme "$SCHEME" \
    -configuration Debug \
    -destination "id=$UDID" \
    -derivedDataPath "$DERIVED_DATA" \
    build >"$LOG" 2>&1; then
    # Compiler errors if there are any, otherwise the end of the log (e.g. signing or scheme problems).
    if grep -qE 'error:' "$LOG"; then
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

xcrun simctl bootstatus "$UDID" -b >"$LOG" 2>&1 || fail "$SIM_NAME didn't finish booting: $(tail -n 5 "$LOG")"
xcrun simctl install "$UDID" "$APP_PATH" >"$LOG" 2>&1 || fail "install failed: $(cat "$LOG")"
xcrun simctl launch --terminate-running-process "$UDID" "$BUNDLE_ID" >"$LOG" 2>&1 \
    || fail "launch failed: $(cat "$LOG")"

echo "Launched $SCHEME on $SIM_NAME."
