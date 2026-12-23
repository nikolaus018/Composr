#!/bin/zsh
# Rebuilds and opens a separate copy on a throwaway song folder. Silent unless called with `loud`.
cd "$(dirname "$0")/.."
Scripts/app.sh || exit 1
# Someone may be recording in the open copy: never cut that off.
while [ -n "$(/usr/bin/find testhome -name "*.wav" -newermt "8 seconds ago" 2>/dev/null)" ]; do sleep 2; done
A="build/try/Composr Try.app"; [ -f build/try.pid ] && kill "$(cat build/try.pid)" 2>/dev/null; sleep 0.6
rm -rf "$A"; mkdir -p build/try testhome; cp -R build/Composr.app "$A"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier win.ringtwo.composr.try" -c "Set :CFBundleName Composr Try" -c "Set :CFBundleDisplayName Composr Try" "$A/Contents/Info.plist"
codesign --force --sign - --entitlements Resources/Composr.entitlements "$A" 2>/dev/null
L=(-g --env COMPOSR_SILENT=1); [ "$1" = loud ] && L=(--env COMPOSR_LOUD=1)
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$A"
# macOS sometimes needs a moment to notice a replaced app.
for i in 1 2 3 4 5; do sleep 0.7; open -n $L --env COMPOSR_HOME="$PWD/testhome" "$A" 2>/dev/null && break; done
sleep 2; pgrep -f "try/Composr Try.app" | head -1 | tee build/try.pid
