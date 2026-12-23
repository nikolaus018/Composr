#!/bin/zsh
# Builds once, then runs the suites side by side. The allocation tests watch the heap, so they get their own process.
cd "$(dirname "$0")/.."
export COMPOSR_TESTING=1
F=(-c release --scratch-path .build-test -Xswiftc -enable-testing)
swift build --build-tests $F 2>&1 | grep -E "error:" && exit 1
T=$(mktemp -d); i=0
for f in "ComposrCoreTests" "TimingTests|MixTests" "RealTimeTests" "SoundTests" "AudioClipTests"; do
  i=$((i+1)); (swift test --skip-build $F --filter "$f" > $T/$i.txt 2>&1; echo $? > $T/$i.code) &
done
wait
sed $'s/\x1b\\[[0-9;]*m//g' $T/*.txt | grep -E "✘|↳|recorded an issue|Test run with|Fatal|signal" | cut -c1-420
for c in $T/*.code; do [ "$(cat $c)" = 0 ] || exit 1; done
