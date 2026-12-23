#!/bin/zsh
# Builds Composr.app into build/. Signed with your Apple Development certificate if there is one,
# so macOS remembers permissions between builds. COMPOSR_SIGN_ID picks another identity.
cd "$(dirname "$0")/.."
swift build -c release --product Composr 2>&1 | grep -E "error:" && exit 1
A=build/Composr.app; mkdir -p $A/Contents/MacOS $A/Contents/Resources
cp .build/release/Composr $A/Contents/MacOS/Composr
cp Resources/Info.plist $A/Contents/Info.plist
cp Resources/Credits.rtf $A/Contents/Resources/
rsync -a --delete Resources/Packs/ $A/Contents/Resources/Packs/
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $A/Contents/Resources/
ID=${COMPOSR_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --sign "${ID:--}" --entitlements Resources/Composr.entitlements $A 2>&1 | grep -v "replacing existing"
echo "Built $A"
