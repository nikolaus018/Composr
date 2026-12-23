#!/bin/zsh
# Rebuilds and opens the app silently on a throwaway song folder.
cd "$(dirname "$0")/.."
Scripts/app.sh || exit 1
[ -f build/try.pid ] && kill "$(cat build/try.pid)" 2>/dev/null; sleep 0.7
COMPOSR_SILENT=1 COMPOSR_HOME="$PWD/testhome" nohup build/Composr.app/Contents/MacOS/Composr > build/try.log 2>&1 &
echo $! > build/try.pid; sleep 2.5; cat build/try.log
