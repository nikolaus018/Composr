#!/bin/zsh
# Plays the real app through its features on throwaway folders: the walkthrough, the gestures, an AI assistant and the Claude window, side by side.
# `mic` tests recording (it has to hear itself), `shots` photographs every screen. Everything else is silent.
cd "$(dirname "$0")/.."
# Where somebody works on the same Mac, a script of their own can say no.
# With COMPOSR_HIDDEN no window ever opens, so nobody is disturbed. COMPOSR_ALLOWED says that somebody was asked and doesn't mind.
[ "$1" != copy ] && [ -z "$COMPOSR_HIDDEN$COMPOSR_ALLOWED" ] && [ -x overnight/away ] && { overnight/away || exit 1; overnight/guard > /dev/null 2>&1 &! }
# Tests run a copy with a name of its own, so they never touch the settings of the real app.
T=build/Test.app
# Several runs may start at once: the first one makes the copy, the others wait for it.
L=build/.test-copy; for i in {1..60}; do mkdir $L 2> /dev/null && break; sleep 0.5; done
if [ ! -e $T ] || [ build/Composr.app/Contents/MacOS/Composr -nt $T/Contents/MacOS/Composr ] || ! codesign --verify $T 2> /dev/null; then
  rm -rf $T; cp -Rc build/Composr.app $T; plutil -replace CFBundleIdentifier -string win.ringtwo.composr.test $T/Contents/Info.plist; plutil -replace LSUIElement -bool true $T/Contents/Info.plist; codesign -f -s - --deep $T 2> /dev/null; touch $T/Contents/MacOS/Composr
fi
rmdir $L 2> /dev/null; [ "$1" = copy ] && exit
run() {
  mkdir -p testhome/$2; [[ $1 != shots && $1 != mic ]] && rm -rf testhome/$2/*.(composr)(N) testhome/$2/Exports
  # Each has settings of its own. When all copies shared them, a random user could switch something off for everyone.
  local A=build/copies/$2.app id=win.ringtwo.composr.test.$2 c
  if [ ! -e $A ] || [ $T/Contents/MacOS/Composr -nt $A/Contents/MacOS/Composr ]; then
    mkdir -p build/copies; rm -rf $A; cp -Rc $T $A; plutil -replace CFBundleIdentifier -string $id $A/Contents/Info.plist; codesign -f -s - $A 2> /dev/null; touch $A/Contents/MacOS/Composr
  fi
  [ "$(plutil -extract LSUIElement raw $A/Contents/Info.plist 2> /dev/null)" = true ] || { echo "FAIL  $A is an old copy"; return 1 }
  defaults delete $id > /dev/null 2>&1
  COMPOSR_SOCKET=/tmp/composr-test-$$-$2.sock COMPOSR_SELFTEST=$1 COMPOSR_HOME="$PWD/testhome/$2" $A/Contents/MacOS/Composr -ApplePersistenceIgnoreState YES; c=$?
  # Nothing of it stays on this Mac.
  defaults delete $id > /dev/null 2>&1; rm -f ~/Library/Preferences/$id.plist; rm -rf ~/Library/Caches/$id
  return $c
}
if [ "$1" = mic ]; then run mic self; exit; fi
export COMPOSR_SILENT=1
[ "$1" = byhand ] && export COMPOSR_CLAUDE="$PWD/Scripts/fake-claude.py"
if [ "$1" = panels ]; then
  # Every panel over every screen, at three window sizes, with and without a conversation, side by side.
  export COMPOSR_CLAUDE="$PWD/Scripts/fake-claude.py"; for k in 0 1 2 3 4 5 6 7 8; do COMPOSR_PART=$k run panels panels$k > build/panels$k.log 2>&1 & done; run newchat newchat > build/panels9.log 2>&1 & wait; cat build/panels[0-9].log; [ $(grep -lE '^ok' build/panels[0-9].log | wc -l) -eq 10 ] || { echo "FAIL  some copies checked nothing"; exit 1 }; ! grep -q FAIL build/panels[0-9].log; exit
fi
if [ "$1" = monkey ]; then
  # Careless users with different habits, side by side. A second argument picks where the habits start.
  export COMPOSR_CLAUDE="$PWD/Scripts/fake-claude.py"; b=${2:-1}; for k in $b $((b + 1)) $((b + 2)) $((b + 3)); do ( export COMPOSR_PART=$k; run monkey monkey$((k - b)) > build/monkey$((k - b)).log 2>&1; c=$?; [ $c = 0 ] || echo "copy $((k - b)) ended with $c" >> build/monkey$((k - b)).log ) & done; wait; cat build/monkey[0123].log; ! grep -qE "FAIL|ended with" build/monkey[0123].log; exit
fi
if [ "$1" = shots ]; then
  # Light and dark at the same time. Pictures land in testhome/dark/shots and testhome/light/shots.
  for l in dark light; do rm -rf testhome/$l/*.(composr)(N) testhome/$l/shots; COMPOSR_LOOK=$l run shots $l & done; wait; exit
fi
if [ -n "$1" ]; then run $1 $1; exit; fi
run hands hands > build/hands.log 2>&1 & H=$!
run assist assist > build/assist.log 2>&1 & A=$!
COMPOSR_CLAUDE="$PWD/Scripts/fake-claude.py" run window window > build/window.log 2>&1 & W=$!
run voice voice > build/voice.log 2>&1 & V=$!
wait $H; b=$?; wait $A; c=$?; wait $W; d=$?; wait $V; e=$?
# Playing in time needs the Mac to itself.
run 1 self; a=$?; cat build/hands.log build/assist.log build/window.log build/voice.log; exit $((a + b + c + d + e))
