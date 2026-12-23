#!/bin/zsh
# Builds Composr.app into build/. Set COMPOSR_SIGN_ID to a signing identity to keep microphone permission between builds.
cd "$(dirname "$0")/.."
swift build -c release --product Composr 2>&1 | grep -E "error:" && exit 1
A=build/Composr.app; mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp .build/release/Composr $A/Contents/MacOS/Composr
cp Resources/Info.plist $A/Contents/Info.plist
cp Resources/Credits.rtf $A/Contents/Resources/
rsync -a --delete Resources/Packs/ $A/Contents/Resources/Packs/
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $A/Contents/Resources/
codesign --force --sign "${COMPOSR_SIGN_ID:--}" --entitlements Resources/Composr.entitlements $A 2>&1 | grep -v "replacing existing"
echo "Built $A"
