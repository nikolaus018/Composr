#!/bin/zsh
# Plays the real app through its features, silently, on a throwaway folder.
cd "$(dirname "$0")/.."
mkdir -p testhome/self
COMPOSR_SELFTEST=${1:-1} COMPOSR_SILENT=1 COMPOSR_HOME="$PWD/testhome/self" build/Composr.app/Contents/MacOS/Composr
