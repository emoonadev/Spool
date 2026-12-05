#!/bin/bash
# agent-device for the Mac app: mac.sh <command> [args...]
# The daemon, not the command, reads the backend setting, so the Mac gets its own daemon
# (separate state directory). Without it, a daemon started for iOS keeps the XCTest backend,
# which hangs on this app.
AGENT_DEVICE_MACOS_APP_BACKEND=native \
    AGENT_DEVICE_STATE_DIR="$HOME/.agent-device-spool-mac" \
    exec agent-device "$@" --session verify-mac
