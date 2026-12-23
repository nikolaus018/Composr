#!/bin/zsh
# Plays the real app through its features on throwaway folders: the walkthrough and the grid gestures, side by side.
# `mic` tests recording (it has to hear itself), `shots` photographs every screen. Everything else is silent.
cd "$(dirname "$0")/.."
run() { mkdir -p testhome/$2; COMPOSR_SELFTEST=$1 COMPOSR_HOME="$PWD/testhome/$2" build/Composr.app/Contents/MacOS/Composr; }
if [ "$1" = mic ]; then run mic self; exit; fi
export COMPOSR_SILENT=1
if [ -n "$1" ]; then run $1 self; exit; fi
run hands hands > build/hands.log 2>&1 &
run 1 self; a=$?; wait; cat build/hands.log; exit $a
