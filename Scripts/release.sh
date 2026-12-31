#!/bin/zsh
# Builds the app for others and packs it: build/release/Composr-<version>.zip. Signed ad hoc on purpose, because a development certificate carries its owner's email address.
cd "$(dirname "$0")/.."; Scripts/app.sh || exit 1
R=build/release; A=$R/Composr.app; rm -rf $R; mkdir -p $R; cp -Rc build/Composr.app $A
[ -d $A/Contents/Resources/Models ] || { echo "error: a release needs the models in Models/. See README, Models."; exit 1 }
# The linker notes where every object file lay on the Mac that built it, home folder included.
for b in $A/Contents/MacOS/Composr $A/Contents/Helpers/composr-mcp; do strip -S $b 2> /dev/null || { echo "error: can't strip $b"; exit 1 }; done
[ $(LC_ALL=C command grep -rlaF "$HOME" $A | wc -l) -eq 0 ] || { echo "error: the app holds paths of this Mac:"; LC_ALL=C command grep -rlaF "$HOME" $A; exit 1 }
codesign --force --sign - $A/Contents/Helpers/composr-mcp 2> /dev/null; codesign --force --sign - --entitlements Resources/Composr.entitlements $A 2> /dev/null; codesign --verify --deep --strict $A || exit 1
codesign -dvv $A 2>&1 | grep -q "Signature=adhoc" || { echo "error: not signed ad hoc"; exit 1 }
Z=$R/Composr-$(plutil -extract CFBundleShortVersionString raw $A/Contents/Info.plist).zip; ditto -c -k --keepParent $A $Z && echo "Packed $Z, $(du -h $Z | cut -f1 | tr -d ' ')"
