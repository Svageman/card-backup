#!/bin/bash
# Makes an old copy of the app, lets it find a newer one, and presses its Update button.
# Runs on GitHub's Macs, after the app has been built.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p screenshots
new_build=$(plutil -extract CFBundleVersion raw "build/Card Backup.app/Contents/Info.plist")
work=$(mktemp -d)

fail() { echo "UPDATE TEST FAILED: $1"; screencapture -x screenshots/update-failed.png || true; exit 1; }
installed_build() { plutil -extract CFBundleVersion raw "$work/Card Backup.app/Contents/Info.plist"; }

pkill -x CardBackup || true
sleep 1
ditto -c -k --keepParent "build/Card Backup.app" "$work/Card-Backup.zip"
cp -R "build/Card Backup.app" "$work/"
plutil -replace CFBundleVersion -string 1 "$work/Card Backup.app/Contents/Info.plist"
codesign --force --sign - "$work/Card Backup.app"

feed() { # writes a release description with the given fingerprint
    printf '{"tag_name":"build-%s","assets":[{"name":"Card-Backup.zip","browser_download_url":"file://%s","digest":"sha256:%s"}]}' \
        "$new_build" "$work/Card-Backup.zip" "$1" > "$work/feed.json"
}
press_update() {
    open --env "CARDBACKUP_UPDATE_FEED=file://$work/feed.json" "$work/Card Backup.app"
    sleep 5
    screencapture -x "screenshots/$1.png"
    osascript -e 'tell application "System Events" to tell process "CardBackup"
        click menu bar item 1 of menu bar 2
        delay 1
        click menu item "Update Now" of menu 1 of menu bar item 1 of menu bar 2
    end tell' || fail "couldn't press Update Now"
    sleep 8
}

# A download that doesn't match its fingerprint must be refused.
feed 0000000000000000000000000000000000000000000000000000000000000000
press_update 5-update-available
[ "$(installed_build)" = 1 ] || fail "a damaged update was installed"
screencapture -x screenshots/6-damaged-update-refused.png
pkill -x CardBackup || true
sleep 1

feed "$(shasum -a 256 "$work/Card-Backup.zip" | cut -d' ' -f1)"
press_update 7-before-update
[ "$(installed_build)" = "$new_build" ] || fail "the app was not replaced"
pgrep -x CardBackup >/dev/null || fail "the app didn't reopen"
codesign --verify --strict "$work/Card Backup.app" || fail "the new app is damaged"
screencapture -x screenshots/8-updated.png
pkill -x CardBackup || true
echo "UPDATE TEST PASSED (1 to $new_build)"
