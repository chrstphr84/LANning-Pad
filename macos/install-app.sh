#!/bin/sh
# Installs dist/LANning Pad.app into /Applications, replacing the copy there.
# Quits the running app first (so the server and port are released) and reopens it after.
set -eu
cd "$(dirname "$0")/.."
APP="/Applications/LANning Pad.app"
ID="io.github.chrstphr84.lanningpad"

was_running=0
if pgrep -f "$APP/Contents/MacOS/LANningPad" >/dev/null; then
	was_running=1
	osascript -e "tell application id \"$ID\" to quit" || true
	i=0
	while pgrep -f "$APP/Contents/MacOS/LANningPad" >/dev/null; do
		i=$((i + 1))
		if [ $i -gt 50 ]; then echo "LANning Pad didn't quit; quit it from the menu bar and run this again." >&2; exit 1; fi
		sleep 0.2
	done
fi

# Copy beside the old app, then swap, so a failed copy never leaves Applications without one.
NEW="/Applications/.LANning Pad (installing).app"
rm -rf "/Applications/.LANning Pad (installing).app"
ditto "dist/LANning Pad.app" "$NEW"
rm -rf "/Applications/LANning Pad.app"
mv "$NEW" "$APP"
echo "Installed $APP ($(defaults read "$APP/Contents/Info" CFBundleShortVersionString))"

if [ $was_running = 1 ]; then open "$APP"; fi
