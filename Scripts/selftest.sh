#!/bin/zsh
# Plays the real app through its features on a throwaway folder. Silent, except `mic`, which has to hear itself.
cd "$(dirname "$0")/.."
mkdir -p testhome/self
[ "$1" = mic ] || export COMPOSR_SILENT=1
COMPOSR_SELFTEST=${1:-1} COMPOSR_HOME="$PWD/testhome/self" build/Composr.app/Contents/MacOS/Composr
