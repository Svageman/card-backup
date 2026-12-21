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

installed_build() { plutil -extract CFBundleVersion raw "$app/Contents/Info.plist"; }
fail() {
    echo "LIVE UPDATE FAILED: $1 (installed build: $(installed_build))"
    screencapture -x screenshots/live-update-failed.png
    gh release upload test-pictures --clobber screenshots/live-update-failed.png
    exit 1
}

# GitHub can keep giving the previous release for a minute or so after publishing.
for _ in $(seq 1 20); do
    seen=$(curl -s https://api.github.com/repos/Svageman/card-backup/releases/latest | plutil -extract tag_name raw - || true)
    echo "Latest release seen: $seen"
    [ "$seen" = "build-$new_build" ] && break
    sleep 10
done

pkill -x CardBackup || true
sleep 1
open "$app"
sleep 8
osascript -e 'tell application "System Events" to tell process "CardBackup"
    click menu bar item 1 of menu bar 2
    delay 1
    click menu item "Update Now" of menu 1 of menu bar item 1 of menu bar 2
end tell'
for _ in $(seq 1 30); do
    sleep 1
    [ "$(installed_build)" = "$new_build" ] && break
done
[ "$(installed_build)" = "$new_build" ] || fail "the app was not replaced"
sleep 4
pgrep -x CardBackup >/dev/null || fail "the app didn't reopen"
echo "LIVE UPDATE PASSED (1 to $new_build)"
