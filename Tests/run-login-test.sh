#!/bin/bash
# Installs the app, checks it asks macOS to open it at login, then checks that it starts
# quietly and that one click on its icon opens the panel. Runs on GitHub's Macs.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p screenshots
fail() { echo "LOGIN TEST FAILED: $1"; build/ui dump || true; screencapture -x screenshots/login-failed.png || true; exit 1; }
panel_open() { build/ui has "Back Up Card"; }

pkill -x CardBackup || true
sleep 1
cp -R "build/Card Backup.app" /Applications/
open "/Applications/Card Backup.app"
sleep 5
panel_open || fail "opening the app by hand should show the panel"
[ "$(defaults read local.cardbackup.app openAtLogin)" = 1 ] || fail "it didn't register to open at login"
sudo sfltool dumpbtm | grep -A12 -i "card backup" | head -30 || true
screencapture -x screenshots/9-login-switch.png

pkill -x CardBackup
killall Dock # a freshly started Dock is how the app recognises a login
sleep 4
open -g "/Applications/Card Backup.app"
sleep 5
pgrep -x CardBackup >/dev/null || fail "the app is not running"
if panel_open; then fail "the panel opened by itself at login"; fi
screencapture -x screenshots/10-quiet-start.png

build/ui icon || fail "couldn't click the icon"
sleep 2
panel_open || fail "clicking the icon didn't open the panel"
screencapture -x screenshots/11-after-click.png
pkill -x CardBackup || true
echo "LOGIN TEST PASSED"
