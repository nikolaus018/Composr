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
# The models that take a reference song apart. They're too big for GitHub, so they lie beside the code in Models/. Cloned, so the copy takes no room.
# Without them everything works except listening to reference songs.
rm -rf $A/Contents/Resources/Models; M=1; for m in StemRoformer BeatThis Structure; do [ -d Models/$m.mlmodelc ] || M=; done
if [ $M ]; then cp -Rc Models $A/Contents/Resources/Models; else echo "note: built without the models in Models/, so this copy can't listen to reference songs. See README, Models."; fi
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns $A/Contents/Resources/
ID=${COMPOSR_SIGN_ID:-$(security find-identity -v -p codesigning | awk '/Apple Development/ {print $2; exit}')}
codesign --force --sign "${ID:--}" $A/Contents/Helpers/composr-mcp 2>&1 | grep -v "replacing existing"
codesign --force --sign "${ID:--}" --entitlements Resources/Composr.entitlements $A 2>&1 | grep -v "replacing existing"
echo "Built $A"
