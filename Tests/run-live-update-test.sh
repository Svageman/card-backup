#!/bin/bash
# After publishing: gives an old copy of the app the real GitHub address, as on a user's Mac,
# and checks that its Update button installs the version that was just published.
set -euo pipefail
cd "$(dirname "$0")/.."
new_build=$(plutil -extract CFBundleVersion raw "build/Card Backup.app/Contents/Info.plist")
app="$(mktemp -d)/Card Backup.app"
cp -R "build/Card Backup.app" "$app"
plutil -replace CFBundleVersion -string 1 "$app/Contents/Info.plist"
codesign --force --sign - "$app"

pkill -x CardBackup || true
sleep 1
open "$app"
sleep 8
osascript -e 'tell application "System Events" to tell process "CardBackup"
    click menu bar item 1 of menu bar 2
    delay 1
    click menu item "Update Now" of menu 1 of menu bar item 1 of menu bar 2
end tell'
sleep 15
[ "$(plutil -extract CFBundleVersion raw "$app/Contents/Info.plist")" = "$new_build" ] || { echo "LIVE UPDATE FAILED"; exit 1; }
pgrep -x CardBackup >/dev/null || { echo "LIVE UPDATE FAILED: the app didn't reopen"; exit 1; }
echo "LIVE UPDATE PASSED (1 to $new_build)"
