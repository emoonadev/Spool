#!/bin/bash
# Build this checkout of Spool and open (or close) an agent-device session on it.
# Usage: session.sh start|stop ios|mac
# Optional: SPOOL_SIM_UDID=<udid> to choose the iOS simulator.
set -euo pipefail

action=${1:?usage: session.sh start|stop ios|mac}
platform=${2:?usage: session.sh start|stop ios|mac}

root=$(git rev-parse --show-toplevel)
base="$root/build/verify" # build/ is git-ignored
dd="$base/dd"
state="$base/state"
session="verify-$platform"
mac_id=dev.emoona.kaset.mac
mac="$(dirname "${BASH_SOURCE[0]}")/mac.sh"
mkdir -p "$state"

build() { # scheme, destination, extra xcodebuild arguments...
    local scheme=$1 destination=$2
    shift 2
    (cd "$root" && xcodegen generate >/dev/null)
    if ! xcodebuild build -project "$root/KasetiOS.xcodeproj" -scheme "$scheme" \
        -destination "$destination" -derivedDataPath "$dd" "$@" >"$base/build-$platform.log" 2>&1; then
        grep -E "error:" "$base/build-$platform.log" | head -20
        echo "BUILD FAILED, full log: $base/build-$platform.log"
        exit 1
    fi
}

# The first open after an install or an upgrade compiles the runner and can time out once.
open_session() { # command to run agent-device with, then the open arguments
    local run=$1
    shift
    "$run" open "$@" >/dev/null 2>&1 || {
        sleep 30
        "$run" open "$@" >/dev/null
    }
}

default_simulator() { # newest iOS runtime that has an "iPhone 17"
    xcrun simctl list devices available -j | python3 -I -c '
import json, re, sys
found = []
for runtime, devices in json.load(sys.stdin)["devices"].items():
    match = re.search(r"SimRuntime\.iOS-(\d+)-(\d+)$", runtime)
    if match:
        found += [((int(match[1]), int(match[2])), d["udid"]) for d in devices if d["name"] == "iPhone 17"]
if not found:
    sys.exit("No iPhone 17 simulator: set SPOOL_SIM_UDID")
print(max(found)[1])'
}

case "$action-$platform" in
start-ios)
    udid=${SPOOL_SIM_UDID:-$(default_simulator)}
    echo "$udid" >"$state/ios-udid"
    if ! xcrun simctl list devices booted | grep -q "$udid"; then
        xcrun simctl boot "$udid"
        touch "$state/ios-booted-by-us"
    fi
    xcrun simctl bootstatus "$udid" >/dev/null
    build KasetiOS "platform=iOS Simulator,id=$udid" CODE_SIGNING_ALLOWED=NO
    xcrun simctl install "$udid" "$dd/Build/Products/Debug-iphonesimulator/KasetiOS.app"
    open_session agent-device dev.emoona.kaset --platform ios --udid "$udid" --session "$session" --relaunch
    echo "ready: session $session on simulator $udid"
    ;;
start-mac)
    # The app keeps the session cookies in the keychain. An ad-hoc signature changes at every
    # build, so macOS asks for the password each time; a stable certificate is allowed once.
    identity=$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')
    if [[ -n "$identity" ]]; then
        build KasetMac "platform=macOS" CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="$identity" \
            DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER=
    else
        echo "no Apple Development certificate: macOS may ask for the keychain password"
        build KasetMac "platform=macOS"
    fi
    app="$dd/Build/Products/Debug/Spool.app"
    if pgrep -f "^/Applications/Spool.app/Contents/MacOS/" >/dev/null; then
        touch "$state/mac-restore-release"
    fi
    if pgrep -x Spool >/dev/null; then
        osascript -e "tell application id \"$mac_id\" to quit"
        sleep 3
    fi
    # Launch by path first: opening by bundle id alone picks the release in /Applications.
    open "$app"
    sleep 5
    open_session "$mac" "$mac_id" --platform macos
    if ! pgrep -f "^$app/Contents/MacOS/" >/dev/null; then
        echo "WRONG APP: the running Spool is not the build at $app"
        exit 1
    fi
    echo "ready: session $session on $app"
    echo "drive it with scripts/mac.sh <command>, not agent-device"
    ;;
stop-ios)
    agent-device close --session "$session" || true
    if [[ -f "$state/ios-booted-by-us" ]]; then
        xcrun simctl shutdown "$(cat "$state/ios-udid")" || true
        rm "$state/ios-booted-by-us"
    fi
    ;;
stop-mac)
    "$mac" close || true
    if pgrep -x Spool >/dev/null; then
        osascript -e "tell application id \"$mac_id\" to quit"
        sleep 2
    fi
    if [[ -f "$state/mac-restore-release" ]]; then
        open /Applications/Spool.app
        rm "$state/mac-restore-release"
    fi
    ;;
*)
    echo "usage: session.sh start|stop ios|mac"
    exit 2
    ;;
esac
