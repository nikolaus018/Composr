#!/bin/zsh
# Everything at once, after a change: builds the app and the tests side by side, then runs what can share the Mac together
# and what needs it alone afterwards. Prints failures and how long each part took. Logs are in build/check.
#   Scripts/check.sh          all of it       Scripts/check.sh fast      without the random users and the timed parts
cd "$(dirname "$0")/.."; mkdir -p build/check; rm -f build/check/*.log(N); export COMPOSR_SILENT=1
t() { local s=$SECONDS; "${@:2}" > build/check/$1.log 2>&1; local c=$?; echo "$([ $c = 0 ] && echo ok || echo FAIL)  $1  $((SECONDS - s)) s"; return $c; }
t app Scripts/app.sh & t unit Scripts/test.sh & wait
[ -n "$(grep -l "Built" build/check/app.log)" ] || { grep error: build/check/app.log; exit 1 }
Scripts/selftest.sh copy
t tracks Scripts/selftest.sh tracks & t hands Scripts/selftest.sh hands & t byhand Scripts/selftest.sh byhand & t assist Scripts/selftest.sh assist & t voice Scripts/selftest.sh voice & t guide Scripts/selftest.sh guide & t panels Scripts/selftest.sh panels & COMPOSR_CLAUDE="$PWD/Scripts/fake-claude.py" t window Scripts/selftest.sh window &
[ "$1" = fast ] || t monkey Scripts/selftest.sh monkey ${RANDOM:0:3} &
wait
# Playing in time and measuring speed need the Mac to themselves, and a moment after everything else has quit.
if [ "$1" != fast ]; then sleep 4; t self Scripts/selftest.sh self; t quick Scripts/selftest.sh quick; t big Scripts/selftest.sh big; fi
! grep -hE "FAIL|✘|↳|ended with|Fatal" build/check/*.log
