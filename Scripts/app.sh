#!/bin/zsh
# Builds Composr.app into build/. Signed with your Apple Development certificate if there is one,
# so macOS remembers permissions between builds. COMPOSR_SIGN_ID picks another identity.
cd "$(dirname "$0")/.."
swift build -c release --product Composr 2>&1 | grep -E "error:" && exit 1
swift build -c release --product composr-mcp 2>&1 | grep -E "error:" && exit 1
A=build/Composr.app; mkdir -p $A/Contents/MacOS $A/Contents/Resources $A/Contents/Helpers
cp .build/release/Composr $A/Contents/MacOS/Composr
# The helper that AI assistants start. It sits inside the app, so moving the app moves both.
cp .build/release/composr-mcp $A/Contents/Helpers/composr-mcp
cp Resources/Info.plist $A/Contents/Info.plist
cp Resources/Credits.rtf $A/Contents/Resources/
rsync -a --delete Resources/Packs/ $A/Contents/Resources/Packs/
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $A/Contents/Resources/
ID=${COMPOSR_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --sign "${ID:--}" $A/Contents/Helpers/composr-mcp 2>&1 | grep -v "replacing existing"
codesign --force --sign "${ID:--}" --entitlements Resources/Composr.entitlements $A 2>&1 | grep -v "replacing existing"
# The models that take a song apart come from Passable. A copy of its own keeps Composr working without it, and takes no extra room on disk.
M="$HOME/Library/Application Support/Composr/Models"; mkdir -p "$M"
for m in StemRoformer BeatThis Structure; do P=/Applications/Passable.app/Contents/Resources/$m.mlmodelc; [ -d $P ] && [ ! -d "$M/$m.mlmodelc" ] && cp -Rc $P "$M/"; done
echo "Built $A"
