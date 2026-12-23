#!/bin/zsh
# Rebuilds and opens a separate copy with its own songs, for trying things out. Silent unless called with `loud`.
# It lives outside Documents, so macOS has no reason to ask for access to that folder.
cd "$(dirname "$0")/.."
Scripts/app.sh || exit 1
H="$HOME/Library/Application Support/Composr Try"; A="$H/Composr Try.app"; mkdir -p "$H/Songs" build/try
# Someone may be recording in the open copy: never cut that off.
while [ -n "$(/usr/bin/find "$H/Songs" -name "*.wav" -newermt "8 seconds ago" 2>/dev/null)" ]; do sleep 2; done
[ -f build/try.pid ] && kill "$(cat build/try.pid)" 2>/dev/null; sleep 0.6
rm -rf "$A"; cp -R build/Composr.app "$A"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier win.ringtwo.composr.try" -c "Set :CFBundleName Composr Try" -c "Set :CFBundleDisplayName Composr Try" "$A/Contents/Info.plist"
ID=${COMPOSR_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --sign "${ID:--}" --entitlements Resources/Composr.entitlements "$A" 2>/dev/null
L=(-g --env COMPOSR_SILENT=1); [ "$1" = loud ] && L=(--env COMPOSR_LOUD=1)
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$A"
# macOS sometimes needs a moment to notice a replaced app.
for i in 1 2 3 4 5; do sleep 0.7; open -n $L --env COMPOSR_HOME="$H/Songs" "$A" 2>/dev/null && break; done
sleep 2; pgrep -f "Composr Try.app/Contents" | head -1 | tee build/try.pid
