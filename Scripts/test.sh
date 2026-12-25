#!/bin/zsh
# Builds once, then runs the suites side by side. The allocation tests watch the heap, so they get their own process.
# The two slowest sound tests run on their own too; everything else is "all but those", so new tests and new suites are never missed.
cd "$(dirname "$0")/.."
export COMPOSR_TESTING=1
F=(-c release --scratch-path .build-test -Xswiftc -enable-testing)
swift build --build-tests $F 2>&1 | grep -E "error:" && exit 1
T=$(mktemp -d); i=0
for f in "--filter ComposrCoreTests" "--filter TimingTests|MixTests" "--filter RealTimeTests" "--filter everySoundPlaysAndStops" "--filter pitchedSoundsAreInTune" \
         "--filter SoundTests --skip everySoundPlaysAndStops --skip pitchedSoundsAreInTune" "--filter ComposrEngineTests --skip TimingTests|MixTests|RealTimeTests|SoundTests" "--filter ComposrAssistTests"; do
  i=$((i+1)); (swift test --skip-build $F ${=f} > $T/$i.txt 2>&1; echo $? > $T/$i.code) &
done
wait
sed $'s/\x1b\\[[0-9;]*m//g' $T/*.txt | grep -E "✘|↳|recorded an issue|Test run with|Fatal|signal" | grep -vE "Testing Library|Target Platform" | cut -c1-420
for c in $T/*.code; do [ "$(cat $c)" = 0 ] || exit 1; done
