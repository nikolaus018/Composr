#!/bin/zsh
# Plays the real app through its features on throwaway folders: the walkthrough, the gestures, an AI assistant and the Claude window, side by side.
# `mic` tests recording (it has to hear itself), `shots` photographs every screen. Everything else is silent.
cd "$(dirname "$0")/.."
run() {
  mkdir -p testhome/$2; [ $1 = assist ] && rm -rf testhome/assist/*.composr(N) testhome/assist/Exports
  COMPOSR_SOCKET=/tmp/composr-test-$$-$2.sock COMPOSR_SELFTEST=$1 COMPOSR_HOME="$PWD/testhome/$2" build/Composr.app/Contents/MacOS/Composr
}
if [ "$1" = mic ]; then run mic self; exit; fi
export COMPOSR_SILENT=1
if [ "$1" = shots ]; then
  # Light and dark at the same time. Pictures land in testhome/dark/shots and testhome/light/shots.
  for l in dark light; do rm -rf testhome/$l/*.composr(N); COMPOSR_LOOK=$l run shots $l & done; wait; exit
fi
if [ -n "$1" ]; then run $1 $1; exit; fi
run hands hands > build/hands.log 2>&1 & H=$!
run assist assist > build/assist.log 2>&1 & A=$!
COMPOSR_CLAUDE="$PWD/Scripts/fake-claude.py" run window window > build/window.log 2>&1 & W=$!
run 1 self; a=$?; wait $H; b=$?; wait $A; c=$?; wait $W; d=$?; cat build/hands.log build/assist.log build/window.log; exit $((a + b + c + d))
