#!/bin/bash
# races.sh APP [APP ...]   Fails if a page's job is used by two threads at once while pages open.
# Mac: a snapshot build with its own bundle ID, opened RACES_OPENS=2500 times off screen with freed memory
# overwritten, so that a clash ends the app.
# iPhone: set RACES_UDID to your own booted simulator and give simulator builds. 45 pages open there under
# ThreadSanitizer, which names both threads. The build itself needs nothing special.
set -euo pipefail
cd "$(dirname "$0")/../.."
tmp=$(mktemp -d "${TMPDIR:-/tmp}/ink-races.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
fixtures=${INKLING_FIXTURES:-$PWD/../target/fixtures}
late=${RACES_LATE:-1}
status=0
echo "load before $(sysctl -n vm.loadavg)"
if [[ -n ${RACES_UDID:-} ]]; then
  phone="xcrun -sdk iphonesimulator clang -target $(uname -m)-apple-ios26.0-simulator -framework UIKit"
  $phone -O1 -g -fsanitize=thread -fobjc-arc -dynamiclib -framework Foundation -framework QuartzCore compare/app/races.m -o "$tmp/races.dylib"
  tsan=$(xcrun clang -print-resource-dir)/lib/darwin/libclang_rt.tsan_iossim_dynamic.dylib
fi
for app in "$@"; do
  code=0
  if [[ -n ${RACES_UDID:-} ]]; then
    xcrun simctl install "$RACES_UDID" "$app"
    env SIMCTL_CHILD_INKLING_SNAPSHOTS=YES SIMCTL_CHILD_INKLING_FAKE_AI=1 SIMCTL_CHILD_INKLING_SILENT_SPEECH=1 \
      SIMCTL_CHILD_INKLING_DEMO="$PWD/../apple/Demo" SIMCTL_CHILD_INKLING_FIXTURES="$fixtures" \
      SIMCTL_CHILD_INKLING_DATA_DIR="$(mktemp -d "$tmp/data.XXXX")" \
      SIMCTL_CHILD_RACES_OPENS="${RACES_OPENS:-45}" SIMCTL_CHILD_RACES_LATE="$late" \
      SIMCTL_CHILD_TSAN_OPTIONS="ignore_noninstrumented_modules=0:suppress_equal_stacks=0:suppress_equal_addresses=0:abort_on_error=0:exitcode=0:history_size=7" \
      SIMCTL_CHILD_DYLD_INSERT_LIBRARIES="$tsan:$tmp/races.dylib" \
      timeout 280 xcrun simctl launch --console --terminate-running-process "$RACES_UDID" \
      "$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")" </dev/null >"$tmp/log" 2>&1 || code=$?
    # CoreFoundation's own timers trip the sanitizer too, on a lock and not on a dictionary.
    clashes=$(grep -ac "race on NSMutable" "$tmp/log" || true)
    if [[ $clashes != 0 ]]; then code=1; grep -a -A16 "WARNING.*race on NSMutable" "$tmp/log" | cut -c1-160 || true; fi
  else
    clang -O2 -fobjc-arc -dynamiclib -framework AppKit -framework QuartzCore compare/app/races.m -o "$tmp/races.dylib"
    env INKLING_SNAPSHOTS=YES INKLING_FAKE_AI=1 INKLING_SILENT_SPEECH=1 INKLING_MEMORY_KEYS=1 INKLING_FILM=races INKLING_DEMO=bundled \
      INKLING_FIXTURES="$fixtures" INKLING_DATA_DIR="$(mktemp -d "$tmp/data.XXXX")" \
      RACES_OPENS="${RACES_OPENS:-2500}" RACES_LATE="$late" MallocScribble=1 DYLD_INSERT_LIBRARIES="$tmp/races.dylib" \
      timeout 280 "$app/Contents/MacOS/Inkling" </dev/null >"$tmp/log" 2>&1 || code=$?
  fi
  grep -a "^done" "$tmp/log" || { [[ $code != 0 ]] || code=1; tail -2 "$tmp/log"; }
  [[ -z ${RACES_KEEP:-} ]] || cp "$tmp/log" "$RACES_KEEP"
  if [[ $code == 0 ]]; then echo "ok      $app"; else echo "FAILED  $app ($code)"; status=1; fi
done
echo "load after  $(sysctl -n vm.loadavg)"
exit $status
