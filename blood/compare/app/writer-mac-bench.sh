#!/bin/bash
# Run the Mac half of apple/bench.sh without any Simulator contention.
# Same draft, test and transaction, alternating which app runs first.
set -euo pipefail
: "${OUT:?}" "${RUNNER_TEMP:?}"
export PATH="/opt/homebrew/opt/rustup/bin:$HOME/.cargo/bin:$HOME/.blood/bin:$PATH"
export INKLING_CORE_TARGETS="aarch64-apple-darwin" PROFILE=ci
export INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_DATA_DIR="$(mktemp -d)"
export INKLING_FIXTURES="$PWD/target/fixtures"
export TEST_RUNNER_INKLING_SNAPSHOTS=YES TEST_RUNNER_INKLING_FAKE_AI=1
export TEST_RUNNER_INKLING_DATA_DIR="$INKLING_DATA_DIR"
export TEST_RUNNER_INKLING_DEMO="$PWD/apple/Demo" TEST_RUNNER_INKLING_FIXTURES="$INKLING_FIXTURES"
export TEST_RUNNER_INKLING_SNAP_OUT="$INKLING_DATA_DIR/snap"
if [[ ${1:-} == verify || ${1:-} == paired ]]; then export INKLING_CORE_TARGETS="aarch64-apple-darwin aarch64-apple-ios-sim"; fi
timeout 180 rustup toolchain install
timeout 1000 apple/core.sh
mkdir -p target/fixtures
MACOSX_DEPLOYMENT_TARGET=26.0 timeout 420 cargo run -q -p inkling-books --profile ci --target aarch64-apple-darwin --example walden -- target/fixtures/walden.epub
timeout 420 books/fetch-fixtures.sh
(cd blood; blood pkg fetch && ./build.sh mac)
xcodegen generate --spec apple/project.yml --project apple --quiet
opts=(-project apple/Inkling.xcodeproj -scheme MacSnapshots -destination platform=macOS -derivedDataPath "$PWD/target/apple" CODE_SIGNING_ALLOWED=NO)
timeout 550 xcodebuild build-for-testing "${opts[@]}" -quiet
status=0
round() {
  local test=$1 n=$2 samples="$OUT/$1-$2.txt"
  if [[ "$test" == swift ]]; then
    TEST_RUNNER_INKLING_PROBE_OUT="$samples" timeout 120 xcodebuild test-without-building "${opts[@]}" '-only-testing:InklingMacSnapshots/MacSnapshots/typingStaysSmoothIn5000WordDraft()' >"$RUNNER_TEMP/swift-$n.log" 2>&1 || {
      status=$?; tail -20 "$RUNNER_TEMP/swift-$n.log"
    }
  else
    local dir
    dir=$(mktemp -d)
    INKLING_DATA_DIR="$dir" INKLING_DEMO=bundled INKLING_WRITER_PROOF=1 INKLING_WRITER_BENCH=1 timeout 80 blood/out/mac/Inkling.app/Contents/MacOS/Inkling || status=$?
    cp "$dir/mac-typing.txt" "$samples"
  fi
  sort -n "$samples" | awk -v app="$test" -v n="$n" '{t[NR]=$1} END { print app,n,"samples",NR,"median",t[int((NR+1)/2)],"worst",t[NR],"us"; if(NR!=50)exit 1 }'
}
for r in 1 2 3 4 5; do
  uptime
  if (( r % 2 )); then round swift "$r"; round blood "$r"; else round blood "$r"; round swift "$r"; fi
done
timeout 520 blood/compare/app/writer-run.sh mac || status=$?
(cd blood; blood check && blood test && blood lint) || status=$?
if [[ ${1:-} == verify ]]; then
  timeout 1500 blood/compare/app/writer-run.sh phone || status=$?
fi
exit "$status"
