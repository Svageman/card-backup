#!/bin/bash
# Builds "Card Backup.app" and puts it in the build folder.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcode-select -p >/dev/null 2>&1; then
    echo "Apple's free developer tools are needed first. A window will open: click Install,"
    echo "wait for it to finish, then run this again."
    xcode-select --install
    exit 1
fi

swift build -c release --product CardBackup

app="build/Card Backup.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/CardBackup" "$app/Contents/MacOS/CardBackup"
cp Info.plist "$app/Contents/Info.plist"
if [ -n "${BUILD_NUMBER:-}" ]; then
    plutil -replace CFBundleVersion -string "$BUILD_NUMBER" "$app/Contents/Info.plist"
fi
cp AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"

if [ "${OPEN_APP:-yes}" = "no" ]; then exit 0; fi

echo
echo "Done. Opening Card Backup. To keep it, drag it from this folder into Applications."
open -R "$app"
open "$app"
