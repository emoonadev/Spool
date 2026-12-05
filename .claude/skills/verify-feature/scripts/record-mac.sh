#!/bin/bash
# Record the Spool window on macOS: record-mac.sh <seconds> <output.mp4>
# agent-device's native backend cannot record. screencapture only saves the file when it
# reaches its duration (interrupting it loses the video), so choose enough seconds for the
# steps, run this in the background and `wait` for it.
set -euo pipefail

seconds=${1:?usage: record-mac.sh <seconds> <output.mp4>}
out=${2:?usage: record-mac.sh <seconds> <output.mp4>}
mov="${out%.mp4}.mov"

# The window's rectangle is recorded, so anything on top of it would be in the video.
osascript -e 'tell application id "dev.emoona.kaset.mac" to activate'
sleep 1
rect=$(osascript -e 'tell application "System Events" to tell process "Spool" to get {position, size} of window 1' | tr -d ' ')
screencapture -V"$seconds" -x -R"$rect" "$mov" </dev/null
avconvert --source "$mov" --output "$out" --preset PresetHighestQuality --replace >/dev/null
rm "$mov"
echo "$out"
