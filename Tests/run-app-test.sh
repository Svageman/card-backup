#!/bin/bash
# Uses the real app the way a person would: insert a card, name a project, back it up, eject.
# Runs on GitHub's Macs. Needs a disk mounted at /Volumes/TESTDRIVE and the built app.
set -euo pipefail
cd "$(dirname "$0")/.."
project=/Volumes/TESTDRIVE/"Test Project"
mkdir -p card/DCIM/100TEST screenshots

fail() {
    echo "FAILED: $1"
    screencapture -x screenshots/failed.png || true
    sleep 5
    cat ~/Library/Logs/DiagnosticReports/CardBackup*.ips 2>/dev/null | head -c 6000 || true
    exit 1
}
check_running() { pgrep -x CardBackup >/dev/null || fail "the app is not running ($1)"; }

for n in $(seq -w 1 40); do
    head -c 5000000 /dev/urandom > "card/DCIM/100TEST/DSC000$n.ARW"
done
cp Tests/BackupCoreTests/Samples/a.jpg card/DCIM/100TEST/DSC00099.JPG
hdiutil create -quiet -srcfolder card -fs ExFAT -volname TESTCARD card.dmg

defaults write local.cardbackup.app destination /Volumes/TESTDRIVE
open "build/Card Backup.app"
sleep 5
check_running "after opening"
hdiutil attach -quiet card.dmg
sleep 5
check_running "after inserting the card"
screencapture -x screenshots/1-card-inserted.png

osascript -e 'tell application "System Events" to tell process "CardBackup"
    set frontmost to true
    keystroke "Test Project"
    delay 1
    key code 36
end tell'
for n in $(seq 1 60); do
    sleep 0.5
    check_running "while copying"
    [ "$n" = 2 ] && screencapture -x screenshots/2-copying.png
    ls "$project/Backup reports/"*.txt >/dev/null 2>&1 && break
done
grep -h "ALL FILES MATCH" "$project/Backup reports/"*.txt || fail "no successful report"
sleep 2
check_running "after finishing"
screencapture -x screenshots/3-finished.png
[ "$(ls "$project" | grep -cE '^[0-9]{4}_')" = 41 ] || fail "wrong number of files"

osascript <<'SCRIPT' || fail "couldn't press Eject"
tell application "System Events" to tell process "CardBackup"
    set found to ""
    repeat with item_ in (entire contents of window 1)
        if role of item_ is "AXButton" then
            set label_ to ((name of item_) as text) & "/" & ((description of item_) as text)
            set found to found & label_ & ", "
            if label_ contains "Eject Card" then
                click item_
                return "pressed Eject Card"
            end if
        end if
    end repeat
    error "Buttons found: " & found
end tell
SCRIPT
sleep 5
check_running "after ejecting"
screencapture -x screenshots/4-ejected.png
[ ! -d /Volumes/TESTCARD ] || fail "the card was not ejected"
echo "PASSED"
